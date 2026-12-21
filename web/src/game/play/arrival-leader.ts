// The Leading Model of a Unit that arrives (a Deploy, a SUMMON, a Morph, a Faction Indicator, a
// Deep Tunnel): shaded where it may end, snapped to the nearest such spot on a tap, and then the
// other Models placed by hand on the stage. Shared by `entry-pick` and `ability-path`.
import type { Engine } from "../../engine/engine";
import type { DeployReach, GameView, Point } from "../../gen/engine";
import type { LeadingModelDrag } from "../board/board-state";
import { createPathChanges } from "./path-gestures";
import { dragFollower, nearestOpen, tapPlace } from "./path-place";
import { onMap } from "./path-shape";
import { type PathPick, type PathStage, reachFor } from "./path-stage";
import { turned } from "./turn";

export interface ArrivalOptions {
  view: () => GameView;
  engine: () => Engine | null;
}

/** Where the engine may be asked to shade a Deploy's Leading Model; null for any other arrival. */
export const deployReachOf = (pick: PathPick): DeployReach | null =>
  pick.deploy === null
    ? null
    : { unit: pick.unit, via: pick.deploy.via, leader: pick.leader, facing: pick.facing };

/**
 * `shade` redraws the Leading Model's shading; `judge`, where the engine owns more than the
 * spot (a Deploy's start and way), turns the snapped spot into the end and the Deploy to stage.
 */
export function createArrivalLeader(
  stage: PathStage,
  options: ArrivalOptions,
  shade: () => void,
  judge?: (spot: Point) => { to: Point; deploy: NonNullable<PathPick["deploy"]> },
) {
  /** The Leading Model is down on a legal spot and there are Models to set after it. */
  const committed = () => stage.current()?.committed === true;
  /** The shaded centre nearest `asked`, as the engine shades it. */
  const nearest = (pick: PathPick, asked: Point): Point => {
    const engine = options.engine();
    if (engine === null) return asked;
    const reach = deployReachOf(pick);
    const found =
      reach === null
        ? engine.moveReach(options.view(), reachFor(pick))
        : engine.deployReach(options.view(), reach);
    return "ok" in found ? (nearestOpen(found.ok, asked) ?? asked) : asked;
  };
  /** The Leading Model goes to the nearest spot it may end on. */
  const aim = (asked: Point) => {
    const pick = stage.current();
    if (pick === null) return;
    const spot = nearest(pick, asked);
    const judged = judge?.(spot);
    if (judged !== undefined) pick.deploy = judged.deploy;
    stage.stageEnd(judged?.to ?? spot, { commit: true });
    shade();
  };
  const changes = createPathChanges(stage);
  return {
    committed,
    aim,
    /** A tap says where the Leading Model goes, then places or selects the others. */
    tapEnd(world: Point): boolean {
      if (committed()) return tapPlace(stage, world);
      aim(onMap(options.view(), world));
      return true;
    },
    draggable: (unit: number) => committed() && stage.current()?.unit === unit,
    /** Only the other Models are dragged; the Leading Model is re-aimed by a tap, or X. */
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      const pick = stage.current();
      if (pick?.unit === unit && committed() && leading_model !== pick.leader) {
        dragFollower(stage, phase, leading_model, to);
      }
    },
    /** A turn: of the Model by hand, or of the end the Leading Model aims for, snapped anew. */
    turn(step: number): boolean {
      const pick = stage.current();
      if (pick === null || !stage.turnable()) return false;
      if (pick.focus !== null) return changes.turn(step);
      pick.facing = turned(stage.endFacing(), step);
      if (pick.end === null) {
        stage.reach();
        shade();
      } else aim(pick.end);
      return true;
    },
  };
}
