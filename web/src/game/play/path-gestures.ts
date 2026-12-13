// What the player does on the board to an open pick: drag, tap, turn, change of path kind.
import type { Point } from "../../gen/engine";
import type { LeadingModelDrag } from "../board/board-state";
import { stuckAt } from "./path-answer";
import { onGhost, onMap } from "./path-shape";
import type { PathPick, PathStage } from "./path-stage";
import type { PathKind } from "./staged";
import { turned } from "./turn";

export function createPathGestures(stage: PathStage) {
  const { options } = stage;

  const start = (unit: number, kind: PathKind, leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    stage.begin(newPick({ unit, kind, leader, stuck, distance: null, targets: [] }));
  };
  const place = (pick: PathPick, phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick.end === null) return;
    const old = pick.hands.find((hand) => hand.model === model);
    const others = pick.hands.filter((hand) => hand.model !== model);
    const by = { x: at.x - pick.end.x, y: at.y - pick.end.y };
    pick.focus = phase === "cancel" ? null : model;
    const hand = old?.facing === undefined ? { model, by } : { model, by, facing: old.facing };
    pick.hands = phase === "cancel" ? others : [...others, hand];
    stage.stageEnd(pick.end);
  };
  const drag = ({ phase, unit, leading_model, to }: LeadingModelDrag) => {
    const pick = stage.current();
    if (pick === null || pick.unit !== unit) return;
    // After an end, any Model but the Leading Model is put down by hand.
    const by_hand = pick.leader !== leading_model && pick.end !== null && pick.stuck === null;
    if (by_hand) return place(pick, phase, leading_model, to);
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
    if (pick !== null) pick.focus = null;
    stage.stageEnd(to);
  };
  /** A tap on empty board says where to go, when a path is being picked. */
  const tapEnd = (world: Point): boolean => {
    const pick = stage.current();
    if (pick === null) return false;
    const staged =
      pick.end === null ? null : { unit: pick.unit, leader: pick.leader, to: pick.end };
    // The first click on the ghost is half of a double: it does not nudge the end.
    if (staged !== null && onGhost(options.view(), staged, world)) return true;
    pick.focus = null;
    stage.stageEnd(onMap(options.view(), world));
    return true;
  };

  return { start, drag, tapEnd };
}

type PickStart = Pick<PathPick, "unit" | "kind" | "leader" | "stuck" | "distance" | "targets">;

/** A path just opened: no end, nothing put by hand, every facing kept. */
export function newPick(start: PickStart): PathPick {
  return { ...start, end: null, placed: [], hands: [], facing: null, focus: null };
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
