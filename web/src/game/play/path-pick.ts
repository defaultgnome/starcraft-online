// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
import { createSignal } from "solid-js";
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { GameView, Move, MoveKind, Point, Unit } from "../../gen/engine";
import { type HandPlaced, previewOf as askPreview } from "../board/board-queries";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, hand_words, problem_words } from "./action-words";
import type { Declared } from "./charge-memory";
import type { PathKind, Staged } from "./staged";

export interface PathPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

export interface Preview {
  lines: string[];
  /** The Staged Action can be sent, as far as this screen knows. */
  ready: boolean;
  /** Models the Action would remove. */
  lost: number[];
  /** A Disengage that fails (R-063). */
  failed?: boolean;
  /** The Action is refused or its placement was: drawn red at the ghost. */
  bad?: true;
  /** The Unit whose Models go, where it is not the selected one (an ability's move). */
  mover?: number;
}

interface Pick {
  unit: number;
  kind: PathKind | "charge_move";
  leader: number;
  /** Where a Leading Model with no way out stays, to Disengage and fail (R-063); else `null`. */
  stuck: Point | null;
  /** The roll of a Charge move; null where the Unit's Speed rules. */
  distance: number | null;
  targets: number[] | null;
  /** Where the end was last staged; null before the first. */
  end: Point | null;
  /** Trailing followers the player put down by hand for that end (R-001). */
  placed: HandPlaced[];
}

/**
 * Soft limit: the longest reach `moveReach` is asked to shade, in world units. A longer Charge
 * Roll is shaded only this far; its end is still previewed and checked at the full distance.
 */
const reach_distance_world_max = 3000;

/** Soft limit: world units around the ghost's Base that still count as pointing at it. */
const ghost_slop_world = 40;

/** How the Models after the Leading Model are placed. Session-only, like the board's tools. */
export type Formation = "auto" | "keep";
const [formation, setFormationSignal] = createSignal<Formation>("auto");
// A plain value beside the signal: a switch and its reset run in the same tick.
let formation_now: Formation = "auto";
const setFormationRaw = (mode: Formation) => {
  formation_now = mode;
  setFormationSignal(mode);
};
export { formation };

const unknown_declaration =
  "The declared Leading Model and targets are not known here; Confirm checks them.";

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createPathPick(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: Pick | null = null;
  // Beside it, for the Formation control: the Unit whose path is open.
  const [open, setOpen] = createSignal<number | null>(null, { ownedWrite: true });

  const stageEnd = (to: Point, placed: HandPlaced[] = []) => {
    if (pick === null) return;
    pick.end = to;
    pick.placed = placed;
    const { unit, kind, leader } = pick;
    options.board.setDraft(moveOf(pick, to));
    options.board.setPlaced(placed);
    options.stage({ kind, unit, leader, to });
  };
  // Hand placements as the formation has them: Keep shape fills the rest from the start.
  const filled = (to: Point, hands: HandPlaced[]): HandPlaced[] => {
    if (pick === null || formation_now !== "keep") return hands;
    const starts = byId(options.view().units, pick.unit)?.models.map((m) => m.position) ?? [];
    return keptShape(starts, pick.leader, to, hands, options.view());
  };
  // The Leading Model's end moves, and the hand placements go with it.
  const aim = (to: Point) => {
    if (pick === null) return;
    const hands = pick.end === null ? [] : shifted(pick.placed, pick.end, to, options.view());
    stageEnd(to, filled(to, hands));
  };
  const place = (phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick === null || pick.end === null) return;
    const others = pick.placed.filter((hand) => hand.model !== model);
    stageEnd(pick.end, filled(pick.end, phase === "cancel" ? others : [...others, { model, at }]));
  };
  const reset = () => {
    if (pick?.end) stageEnd(pick.end, filled(pick.end, []));
  };
  const begin = (next: Pick) => {
    pick = next;
    setOpen(next.unit);
    const { unit, leader, distance } = next;
    const reach = distance === null ? null : Math.min(distance, reach_distance_world_max);
    options.board.setReach({ unit, leader, distance: reach });
    // The reach shows no end, so staying is staged at once; another end can still be aimed.
    if (next.stuck !== null) stageEnd(next.stuck);
  };
  const start = (unit: number, kind: PathKind, leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    begin({ unit, kind, leader, stuck, distance: null, targets: [], end: null, placed: [] });
  };

  return {
    start,
    startCharge(unit: number, distance: number, { leader, targets }: Declared) {
      const kind = "charge_move";
      begin({ unit, kind, leader, stuck: null, distance, targets, end: null, placed: [] });
    },
    drop() {
      pick = null;
      setOpen(null);
      options.board.setReach(null);
      options.board.setDraft(null);
      options.board.setPlaced([]);
    },
    /** The Unit whose path is open, as a signal. */
    open,
    formation,
    setFormation(mode: Formation) {
      if (mode === formation_now) return;
      setFormationRaw(mode);
      reset();
    },
    /** Drops the Models placed by hand (Keep shape keeps its shape). */
    reset,
    /** Another path kind, keeping the end and the hand placements; false if it cannot. */
    rekind(unit: number, kind: PathKind): boolean {
      if (pick === null || pick.unit !== unit || pick.end === null || pick.stuck !== null) {
        return false;
      }
      if (pick.kind === kind || !isSwap(pick.kind) || !isSwap(kind)) return false;
      pick.kind = kind;
      stageEnd(pick.end, pick.placed);
      return true;
    },
    draggable: (unit: Unit) => pick?.unit === unit.id,
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      if (pick === null || pick.unit !== unit) return;
      // After an end, any Model but the Leading Model is put down by hand.
      const by_hand = pick.leader !== leading_model && pick.end !== null && pick.stuck === null;
      if (by_hand) return place(phase, leading_model, to);
      if (phase === "cancel") {
        pick.end = null;
        pick.placed = [];
        options.board.setDraft(null);
        options.board.setPlaced([]);
        return options.stage(null);
      }
      if (pick.leader !== leading_model) {
        // The Charge declared its Leading Model; another Model cannot take over.
        if (pick.kind === "charge_move") return;
        start(unit, pick.kind, leading_model);
      }
      aim(to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (pick === null) return false;
      const staged =
        pick.end === null ? null : { unit: pick.unit, leader: pick.leader, to: pick.end };
      // The first click on the ghost is half of a double: it does not nudge the end.
      if (staged !== null && onGhost(options.view(), staged, world)) return true;
      aim(onMap(options.view(), world));
      return true;
    },
    /** What the board's engine answer says of a staged path. */
    preview(staged: PathStaged): Preview {
      const blind = pick?.kind === "charge_move" && pick.targets === null;
      const found = previewOf(staged, options.board, blind);
      return blind ? { ...found, lines: [...found.lines, unknown_declaration] } : found;
    },
    /** The staged path as sent: with the Models placed by hand, once the engine takes them all. */
    withFollowers(staged: PathStaged): PathStaged {
      if (pick === null || pick.placed.length === 0) return staged;
      const answer = options.board.preview();
      // The board's answer, unless it is not about this end and placement yet (read before flush).
      const fresh =
        answer.kind === "ok" &&
        sameEnd(answer.value.move, staged) &&
        answer.value.placed === pick.placed;
      const current = fresh
        ? answer
        : askPreview(options.engine(), options.view(), moveOf(pick, staged.to), pick.placed);
      if (current.kind !== "ok" || current.value.manual.length === 0) return staged;
      return { ...staged, followers: current.value.manual };
    },
  };
}

const move_kinds: Record<Pick["kind"], MoveKind> = {
  move: "move",
  run: "run",
  disengage: "disengage",
  charge_move: "charge",
};

/** The move the engine judges for the pick's Leading Model going to `to`. */
function moveOf({ unit, kind, leader, distance, targets }: Pick, to: Point): Move {
  const charge_targets = targets ?? [];
  const waypoints = null;
  const ability = null;
  return { kind: move_kinds[kind], unit, leader, to, waypoints, distance, charge_targets, ability };
}

const isSwap = (kind: Pick["kind"]) => kind === "move" || kind === "run";

/** Hand placements carried along with the end: each keeps its offset from the Leading Model. */
export function shifted(
  placed: HandPlaced[],
  from: Point,
  to: Point,
  map: { map: GameView["map"] },
): HandPlaced[] {
  const by = { x: to.x - from.x, y: to.y - from.y };
  return placed.map(({ model, at }) => ({
    model,
    at: onMap(map, { x: at.x + by.x, y: at.y + by.y }),
  }));
}

/** `placed`, and every other Model but the leader at its start plus the leader's offset. */
export function keptShape(
  starts: Point[],
  leader: number,
  end: Point,
  placed: HandPlaced[],
  map: { map: GameView["map"] },
): HandPlaced[] {
  const from = starts[leader];
  if (from === undefined) return placed;
  const kept = starts.flatMap((at, model) => {
    if (model === leader || placed.some((hand) => hand.model === model)) return [];
    return [{ model, at: onMap(map, { x: at.x + end.x - from.x, y: at.y + end.y - from.y }) }];
  });
  return [...placed, ...kept];
}

/** Whether a tapped place is the staged end's ghost. */
export function onGhost(
  view: GameView,
  staged: { unit: number; leader: number; to: Point },
  world: Point,
): boolean {
  const radius = byId(view.units, staged.unit)?.models[staged.leader]?.base.circle.radius ?? 0;
  return Math.hypot(world.x - staged.to.x, world.y - staged.to.y) <= radius + ghost_slop_world;
}

function sameEnd(move: Move, { unit, leader, to }: PathStaged): boolean {
  return move.unit === unit && move.leader === leader && move.to.x === to.x && move.to.y === to.y;
}

export type PathStaged = Extract<Staged, { kind: PathKind | "charge_move" }>;

/** A tapped place as the engine takes it: whole units, on the map. */
export function onMap(view: { map: GameView["map"] }, world: Point): Point {
  const { width, height } = view.map;
  const within = (value: number, max: number) => Math.min(Math.max(Math.round(value), 0), max);
  return { x: within(world.x, width), y: within(world.y, height) };
}

// Staying where it stands, as a Disengage that fails: when the engine says it would (R-063).
function stuckAt(options: PathPickOptions, unit: number, leader: number): Point | null {
  const engine = options.engine();
  const view = options.view();
  const at = byId(view.units, unit)?.models[leader]?.position;
  if (engine === null || at === undefined) return null;
  const stay: Move = {
    kind: "disengage",
    unit,
    leader,
    to: at,
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability: null,
  };
  const check = engine.checkMove(view, stay);
  return "ok" in check && check.ok.problem === "disengage_fails" ? at : null;
}

// `blind`: a Charge move whose declaration was not heard, so only the engine can refuse it.
function previewOf(staged: PathStaged, board: BoardModel, blind: boolean): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, lost, hand_problem, reach } = answer.value;
  // An answer about an earlier drag frame says nothing of this one.
  if (!sameEnd(move, staged)) return { ...not_ready, lines: [] };
  if (check.problem === "disengage_fails") {
    const lines = [problem_words.disengage_fails];
    return { lines, ready: true, lost: [staged.leader], failed: true, bad: true };
  }
  const label = staged.kind === "charge_move" ? action_labels.charge : action_labels[staged.kind];
  const of = reach === null ? "" : ` / ${inchLabel(reach)}`;
  const lines = [`${label} ${inchLabel(check.length)}${of}`];
  if (check.problem !== null) {
    return { lines: [...lines, problem_words[check.problem]], ready: blind, lost: [], bad: true };
  }
  if (hand_problem !== null) {
    // Still sendable: the player may accept the removal instead of placing again.
    return { lines: [...lines, hand_words[hand_problem]], ready: true, lost, bad: true };
  }
  return { lines, ready: true, lost };
}
