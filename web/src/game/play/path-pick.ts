// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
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

const unknown_declaration =
  "The declared Leading Model and targets are not known here; Confirm checks them.";

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createPathPick(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: Pick | null = null;

  const stageEnd = (to: Point, placed: HandPlaced[] = []) => {
    if (pick === null) return;
    pick.end = to;
    pick.placed = placed;
    const { unit, kind, leader } = pick;
    options.board.setDraft(moveOf(pick, to));
    options.board.setPlaced(placed);
    options.stage({ kind, unit, leader, to });
  };
  // The models a drag may place by hand: those the engine cannot place, and those already put.
  const trailing = (): number[] => {
    const answer = options.board.preview();
    const same = answer.kind === "ok" && answer.value.move.unit === pick?.unit;
    const lost = answer.kind === "ok" && same ? answer.value.lost : [];
    return [...lost, ...(pick?.placed ?? []).map((hand) => hand.model)];
  };
  const place = (phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick === null || pick.end === null) return;
    const others = pick.placed.filter((hand) => hand.model !== model);
    stageEnd(pick.end, phase === "cancel" ? others : [...others, { model, at }]);
  };
  const begin = (next: Pick) => {
    pick = next;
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
      options.board.setReach(null);
      options.board.setDraft(null);
      options.board.setPlaced([]);
    },
    draggable: (unit: Unit) => pick?.unit === unit.id,
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      if (pick === null || pick.unit !== unit) return;
      const by_hand = pick.leader !== leading_model && trailing().includes(leading_model);
      if (by_hand) return place(phase, leading_model, to);
      if (phase === "cancel") {
        options.board.setDraft(null);
        options.board.setPlaced([]);
        return options.stage(null);
      }
      if (pick.leader !== leading_model) {
        // The Charge declared its Leading Model; another Model cannot take over.
        if (pick.kind === "charge_move") return;
        start(unit, pick.kind, leading_model);
      }
      stageEnd(to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (pick === null) return false;
      stageEnd(onMap(options.view(), world));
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

function sameEnd(move: Move, { unit, leader, to }: PathStaged): boolean {
  return move.unit === unit && move.leader === leader && move.to.x === to.x && move.to.y === to.y;
}

export type PathStaged = Extract<Staged, { kind: PathKind | "charge_move" }>;

/** A tapped place as the engine takes it: whole units, on the map. */
export function onMap(view: GameView, world: Point): Point {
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
  const { move, check, lost, hand_problem } = answer.value;
  // An answer about an earlier drag frame says nothing of this one.
  if (!sameEnd(move, staged)) return { ...not_ready, lines: [] };
  if (check.problem === "disengage_fails") {
    const lines = [problem_words.disengage_fails];
    return { lines, ready: true, lost: [staged.leader], failed: true };
  }
  const label = staged.kind === "charge_move" ? action_labels.charge : action_labels[staged.kind];
  const lines = [`${label} ${inchLabel(check.length)}`];
  if (check.problem !== null) {
    return { lines: [...lines, problem_words[check.problem]], ready: blind, lost: [] };
  }
  if (hand_problem !== null) {
    // Still sendable: the player may accept the removal instead of placing again.
    return { lines: [...lines, hand_words[hand_problem]], ready: true, lost };
  }
  return { lines, ready: true, lost };
}
