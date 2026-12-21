// An ability's path, aimed on the same stage as a Move's: the Leading Model's end, then the other
// Models by hand. A Unit an ability brings or sets (SUMMON, MORPH, a card's Unit, a Deep Tunnel,
// a Faction Indicator) is held by the board as a stand-in while it arrives.
import type { Point } from "../../gen/engine";
import type { LeadingModelDrag } from "../board/board-state";
import { type DraftPath, type Draft, pathMover } from "./ability-draft";
import type { AbilityPickOptions } from "./ability-pick";
import { type Preview, withFollowers } from "./path-answer";
import { createPathChanges, createPathGestures, newPick } from "./path-gestures";
import { autoCoherency, dragFollower, nearestOpen, tapPlace } from "./path-place";
import { onMap } from "./path-shape";
import { createPathStage, reachFor } from "./path-stage";
import type { Staged } from "./staged";
import { turned } from "./turn";

export type { Preview };

export function createAbilityPath(
  options: AbilityPickOptions,
  onPath: (path: DraftPath | null) => void,
) {
  const stage = createPathStage({
    ...options,
    stage: (staged) =>
      onPath(
        staged !== null && "leader" in staged && "to" in staged
          ? { leader: staged.leader, to: staged.to, facing: staged.facing ?? null }
          : null,
      ),
  });
  // Plain values: a tap in the tick the path was opened must see them.
  let key: string | null = null;
  let arrives = false;

  const shades = shading(options, stage);
  const { committed, dropShading, shadeDeploy } = shades;
  const drop = () => {
    stage.drop();
    key = null;
    arrives = false;
    options.board.setArriving(null);
    dropShading();
  };

  return {
    /** Opens, moves or closes the path to follow the draft; true where it was opened anew. */
    sync(draft: Draft): boolean {
      const mover =
        draft.aim === "path" ? pathMover(options.view(), options.content(), draft) : null;
      const next =
        mover === null
          ? null
          : JSON.stringify([mover.unit, mover.ability, mover.deploy, mover.standIn?.models.length]);
      // A path taken back out of the draft starts the stage anew.
      const open = stage.current();
      const cleared = draft.path === null && open !== null && open.end !== null;
      if (next === key && !cleared) return false;
      drop();
      if (mover === null) return true;
      key = next;
      options.board.setArriving(mover.standIn);
      arrives = mover.standIn !== null || mover.deploy !== null || draft.mode === "input";
      const start = { unit: mover.unit, kind: "move", leader: 0, stuck: null } as const;
      const pick = newPick({ ...start, distance: null, targets: [] });
      const { ability, deploy } = mover;
      stage.begin({ ...pick, chosen: true, ability, deploy });
      shadeDeploy();
      return true;
    },
    committed,
    drop,
    ...gesturesOf(options, stage, { arrives: () => arrives, ...shades }),
  };
}

type PathStage = ReturnType<typeof createPathStage>;

/** The shading an ability path shows, and the taps that depend on what is down. */
function shading(options: AbilityPickOptions, stage: PathStage) {
  let zones = false;
  /** The Leading Model is down and there are Models to set after it. */
  const committed = () => {
    const pick = stage.current();
    return pick?.committed === true && (options.board.unitOf(pick.unit)?.models.length ?? 0) > 1;
  };
  /**
   * A lone Model has no Followers to place, so it is never "down": it stays aimed by taps and
   * drags, and its shading stays, as an ability's end always was.
   */
  const settled = <T>(run: () => T): T => {
    const found = run();
    const pick = stage.current();
    if (pick?.committed && !committed()) {
      pick.committed = false;
      stage.reach();
    }
    return found;
  };
  /** A Deploy's shading is the engine's `deployReach`: the stage shows none for it. */
  const shadeDeploy = () => {
    const pick = stage.current();
    const via = pick?.deploy?.via;
    const asking = pick != null && via !== undefined && !committed();
    const reach = asking
      ? { unit: pick.unit, via, leader: pick.leader, facing: pick.facing }
      : null;
    options.board.setDeployReach(reach);
    // The Zones of Influence are drawn while a Unit is set from Reserves.
    if (zones !== (via !== undefined))
      options.board.setDeployPick(via === undefined ? null : { edges: [] });
    zones = via !== undefined;
  };
  /** The shaded centre nearest `world`, as the engine shades it. */
  const nearestCentre = (world: Point): Point => {
    const pick = stage.current();
    const [engine, view] = [options.engine(), options.view()];
    const asked = onMap(view, world);
    if (pick === null || engine === null) return asked;
    const { deploy } = pick;
    const found =
      deploy === null
        ? engine.moveReach(view, reachFor(pick))
        : engine.deployReach(view, {
            unit: pick.unit,
            via: deploy.via,
            leader: pick.leader,
            facing: pick.facing,
          });
    return "ok" in found ? (nearestOpen(found.ok, asked) ?? asked) : asked;
  };
  return {
    committed,
    settled,
    shadeDeploy,
    nearestCentre,
    dropShading: () => {
      options.board.setDeployReach(null);
      if (zones) options.board.setDeployPick(null);
      zones = false;
    },
  };
}

type Shades = ReturnType<typeof shading> & { arrives: () => boolean };

/** Taps, drags and turns of an ability path. */
function gesturesOf(options: AbilityPickOptions, stage: PathStage, shades: Shades) {
  const { committed, settled, shadeDeploy, nearestCentre } = shades;
  const gestures = createPathGestures(stage);
  const changes = createPathChanges(stage);
  return {
    /** A tap says where the Leading Model goes, then places or selects the others. */
    tapEnd(world: Point): boolean {
      if (stage.current() === null) return false;
      if (committed()) return tapPlace(stage, world);
      if (!shades.arrives()) return settled(() => gestures.tapEnd(world));
      settled(() => stage.stageEnd(nearestCentre(world), { commit: true }));
      shadeDeploy();
      return true;
    },
    draggable: (unitId: number) =>
      stage.current()?.unit === unitId && (!shades.arrives() || committed()),
    // ponytail: an arrival's Leading Model is re-aimed by a tap; Followers down, X starts over.
    drag(drag: LeadingModelDrag) {
      const pick = stage.current();
      if (pick === null || pick.unit !== drag.unit) return;
      if (!shades.arrives()) return settled(() => gestures.drag(drag));
      if (committed() && drag.leading_model !== pick.leader) {
        dragFollower(stage, drag.phase, drag.leading_model, drag.to);
      }
    },
    turnable: stage.turnable,
    turn(step: number): boolean {
      const pick = stage.current();
      if (pick === null || !stage.turnable()) return false;
      // An arrival with no end yet has no spot to turn in place: only the way it will face.
      if (shades.arrives() && pick.end === null && pick.focus === null) {
        pick.facing = turned(stage.endFacing(), step);
        stage.reach();
        shadeDeploy();
        return true;
      }
      const done = settled(() => changes.turn(step));
      shadeDeploy();
      return done;
    },
    autoCoherency: () => autoCoherency(stage),
    /** The staged ability with every Model placed by hand sent in its path. */
    withFollowers<S extends Staged>(staged: S): S {
      const pick = stage.current();
      if (pick === null || !("path" in staged) || staged.path === null) return staged;
      const sent = withFollowers(options, pick, { unit: pick.unit, ...staged.path });
      const { followers = [], follower_facings = [] } = sent;
      return { ...staged, path: { ...staged.path, followers, follower_facings } };
    },
  };
}
