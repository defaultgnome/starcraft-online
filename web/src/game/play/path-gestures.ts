// What the player does on the board to an open pick: drag, tap, turn, change of path kind.
import type { Model, Point } from "../../gen/engine";
import { baseReach } from "../board/base-shape";
import { judgedEnd } from "../board/board-queries";
import type { LeadingModelDrag } from "../board/board-state";
import { moveOf, stuckAt } from "./path-answer";
import { putDown, snapFollower, tapPlace } from "./path-place";
import { onMap } from "./path-shape";
import type { PathPick, PathStage } from "./path-stage";
import type { PathKind } from "./staged";
import { turned } from "./turn";

export function createPathGestures(stage: PathStage) {
  const { options } = stage;

  const start = (unit: number, kind: PathKind | "close_ranks", leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    stage.begin(newPick({ unit, kind, leader, stuck, distance: null, targets: [] }));
  };
  const place = (pick: PathPick, phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick.end === null) return;
    // Under the drag it stays where it is held, red where illegal; it snaps on release (#89).
    if (phase === "move") return putDown(stage, model, onMap(options.view(), at));
    if (phase === "end") return putDown(stage, model, snapFollower(stage, model, at));
    pick.hands = pick.hands.filter((hand) => hand.model !== model);
    pick.focus = null;
    stage.stageEnd(pick.end);
  };
  const drag = ({ phase, unit, leading_model, to }: LeadingModelDrag) => {
    const pick = stage.current();
    if (pick === null || pick.unit !== unit) return;
    // With the Leading Model down, the others are moved and it stays (#79).
    if (pick.committed) {
      if (leading_model !== pick.leader) place(pick, phase, leading_model, to);
      return;
    }
    if (phase === "cancel") {
      pick.end = null;
      pick.placed = [];
      pick.hands = [];
      options.board.setDraft(null);
      options.board.setPlaced([]);
      return options.stage(null);
    }
    if (pick.leader !== leading_model) {
      // The Charge declared its Leading Model; another Model cannot take over.
      if (pick.kind === "charge_move") return;
      start(unit, pick.kind, leading_model);
    }
    const open = stage.current();
    if (open === null) return;
    open.chosen = true;
    open.focus = null;
    stage.reach();
    stage.stageEnd(to, { commit: phase === "end", held: phase === "move" });
  };
  /** A tap says where the Leading Model goes, then places or selects the others. */
  const tapEnd = (world: Point): boolean => {
    const pick = stage.current();
    if (pick === null) return false;
    if (pick.committed) return tapPlace(stage, world);
    const own = stage.options.view().units.find((each) => each.id === pick.unit)?.models ?? [];
    const near = nearestModel(own, world);
    // A tap on a Model of the Unit says it leads: only its reach is shown.
    if (near?.on && pick.kind !== "charge_move" && pick.stuck === null) {
      pick.leader = near.model;
      pick.chosen = true;
      stage.reach();
      return true;
    }
    const to = onMap(options.view(), world);
    if (near !== null && !pick.chosen) {
      pick.leader = reachingModel(stage, pick, own, to) ?? near.model;
    }
    pick.focus = null;
    stage.stageEnd(to, { commit: true });
    return true;
  };

  /** A tap at `world` would change nothing: it is on the Model already said to lead. */
  const onLeader = (world: Point): boolean => {
    const pick = stage.current();
    if (pick === null) return false;
    const own = stage.options.view().units.find((each) => each.id === pick.unit)?.models ?? [];
    const near = nearestModel(own, world);
    const said = pick.chosen || own.length === 1;
    return said && near?.on === true && near.model === pick.leader;
  };

  return { start, drag, tapEnd, onLeader };
}

/**
 * The Model nearest `to` that can end on it, the reach shaded being every Model's; with none, the
 * nearest that can end somewhere for it (a Close Ranks aimed too far: a pinned Model cannot).
 */
function reachingModel(
  { options }: PathStage,
  pick: PathPick,
  models: Model[],
  to: Point,
): number | undefined {
  const away = ({ position }: Model) => Math.hypot(to.x - position.x, to.y - position.y);
  const nearest = [...models.entries()].sort(([, a], [, b]) => away(a) - away(b));
  let snaps: number | undefined;
  for (const [leader] of nearest) {
    const found = judgedEnd(options.engine(), options.view(), moveOf({ ...pick, leader }, to));
    if (!found.legal) continue;
    if (found.to.x === to.x && found.to.y === to.y) return leader;
    snaps ??= leader;
  }
  return snaps;
}

/** The Model nearest `world`, and whether `world` is on it. */
function nearestModel(models: Model[], world: Point): { model: number; on: boolean } | null {
  let best: { model: number; on: boolean; away: number } | null = null;
  for (const [model, { position, base }] of models.entries()) {
    const away = Math.hypot(world.x - position.x, world.y - position.y);
    if (best === null || away < best.away) best = { model, on: away <= baseReach(base), away };
  }
  return best;
}

type PickStart = Pick<PathPick, "unit" | "kind" | "leader" | "stuck" | "distance" | "targets">;

/** A path just opened: no end, nothing put by hand, every facing kept. */
export function newPick(start: PickStart): PathPick {
  const open = { chosen: start.kind === "charge_move" || start.stuck !== null, committed: false };
  const none = { end: null, placed: [], hands: [], facing: null, focus: null, selected: null };
  return { ...start, ...open, ...none };
}

/** Turns and path kind changes: they keep the end that was picked. */
export function createPathChanges(stage: PathStage) {
  /**
   * Turns the Leading Model, or the Model last put down by hand, `step` (R-192). With no end
   * picked yet the turn is in place: a zero-length move, which only a Base that is not round
   * can make. False where there is nothing to turn.
   */
  const turn = (step: number): boolean => {
    const pick = stage.current();
    if (pick === null || !stage.turnable()) return false;
    const focus = pick.focus;
    // Turning the Leading Model says it leads.
    pick.chosen = true;
    if (focus === null) pick.facing = turned(stage.endFacing(), step);
    else {
      const was = pick.hands.find((hand) => hand.model === focus);
      if (was === undefined) return false;
      const facing = turned(was.facing ?? stage.endFacing(), step);
      pick.hands = pick.hands.map((hand) => (hand === was ? { ...hand, facing } : hand));
    }
    stage.reach();
    const end = pick.end ?? stage.modelOf(pick.leader)?.position ?? null;
    if (end !== null) stage.stageEnd(end);
    return true;
  };
  /** Another path kind, keeping the end and the hand placements; false if it cannot. */
  const rekind = (unit: number, kind: PathKind): boolean => {
    const pick = stage.current();
    if (pick === null || pick.unit !== unit || pick.end === null || pick.stuck !== null) {
      return false;
    }
    if (pick.kind === kind || !isSwap(pick.kind) || !isSwap(kind)) return false;
    pick.kind = kind;
    stage.stageEnd(pick.end);
    return true;
  };

  return { turn, rekind };
}

const isSwap = (kind: PathPick["kind"]) => kind === "move" || kind === "run";
