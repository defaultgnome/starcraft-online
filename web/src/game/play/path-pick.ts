// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
import { createSignal } from "solid-js";
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { GameView, Move, MoveKind, Point, Unit } from "../../gen/engine";
import { type HandPlaced, previewOf as askPreview } from "../board/board-queries";
import { baseReach } from "../board/base-shape";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, hand_words, problem_words } from "./action-words";
import type { Declared } from "./charge-memory";
import type { PathKind, Staged } from "./staged";
import { turnable, turned } from "./turn";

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
  /** Every follower as staged for that end: the hand placements, and Keep shape's. */
  placed: HandPlaced[];
  /** What the player put down by hand (R-001), as an offset from the end, unclamped. */
  hands: Hand[];
  /** The way the Leading Model ends facing (R-192); null keeps its facing. */
  facing: number | null;
  /** The hand-placed Model the turn controls turn; null: the Leading Model. */
  focus: number | null;
}

interface Hand {
  model: number;
  by: Point;
  /** The way the player turned it (R-192); absent: the Leading Model's end facing. */
  facing?: number;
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
const [formation, setFormation] = createSignal<Formation>("auto");
export { formation };

const unknown_declaration =
  "The declared Leading Model and targets are not known here; Confirm checks them.";

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createPathPick(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: Pick | null = null;
  // Beside it, for the Formation control: the Unit whose path is open.
  const [open, setOpen] = createSignal<number | null>(null, { ownedWrite: true });
  // How many Models the player put by hand (not Keep shape's), for the Reset chip.
  const [handed, setHanded] = createSignal(0, { ownedWrite: true });

  // The hands go with the end, and Keep shape is rebuilt from the start, so an edge clamp
  // never bends what comes back.
  const layout = (to: Point, mode: Formation): HandPlaced[] => {
    if (pick === null) return [];
    const view = options.view();
    const placed = pick.hands.map(({ model, by, facing }) => {
      const at = onMap(view, offsetBy(to, by));
      return facing === undefined ? { model, at } : { model, at, facing };
    });
    if (mode !== "keep") return placed;
    const starts = byId(view.units, pick.unit)?.models.map((m) => m.position) ?? [];
    return keptShape(starts, pick.leader, to, placed, view);
  };
  const stageEnd = (to: Point, mode: Formation = formation()) => {
    if (pick === null) return;
    const placed = layout(to, mode);
    pick.end = to;
    pick.placed = placed;
    setHanded(pick.hands.length);
    const { unit, kind, leader, facing } = pick;
    options.board.setDraft(moveOf(pick, to));
    options.board.setPlaced(placed);
    const faced = facing === null ? {} : { facing };
    options.stage({ kind, unit, leader, to, ...faced });
  };
  const place = (phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick === null || pick.end === null) return;
    const old = pick.hands.find((hand) => hand.model === model);
    const others = pick.hands.filter((hand) => hand.model !== model);
    const by = { x: at.x - pick.end.x, y: at.y - pick.end.y };
    pick.focus = phase === "cancel" ? null : model;
    const hand = old?.facing === undefined ? { model, by } : { model, by, facing: old.facing };
    pick.hands = phase === "cancel" ? others : [...others, hand];
    stageEnd(pick.end);
  };
  const reach = () => {
    if (pick === null) return;
    const { unit, leader, distance, facing } = pick;
    const shown = distance === null ? null : Math.min(distance, reach_distance_world_max);
    options.board.setReach({ unit, leader, distance: shown, facing });
  };
  const modelOf = (index: number) => byId(options.view().units, pick?.unit ?? -1)?.models[index];
  const turnableNow = () => {
    open();
    const model = pick === null ? undefined : modelOf(pick.focus ?? pick.leader);
    return model !== undefined && turnable(model.base);
  };
  // The way the leader would end: the one picked, else the one it has.
  const endFacing = () => pick?.facing ?? modelOf(pick?.leader ?? 0)?.facing ?? 0;
  const reset = (mode: Formation = formation()) => {
    if (pick === null || pick.end === null) return;
    pick.hands = [];
    stageEnd(pick.end, mode);
  };
  const begin = (next: Pick) => {
    pick = next;
    setOpen(next.unit);
    setHanded(0);
    reach();
    // The reach shows no end, so staying is staged at once; another end can still be aimed.
    if (next.stuck !== null) stageEnd(next.stuck);
  };
  const start = (unit: number, kind: PathKind, leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    begin({
      unit,
      kind,
      leader,
      stuck,
      distance: null,
      targets: [],
      end: null,
      placed: [],
      hands: [],
      facing: null,
      focus: null,
    });
  };

  return {
    start,
    startCharge(unit: number, distance: number, { leader, targets }: Declared) {
      const kind = "charge_move";
      begin({
        unit,
        kind,
        leader,
        stuck: null,
        distance,
        targets,
        end: null,
        placed: [],
        hands: [],
        facing: null,
        focus: null,
      });
    },
    drop() {
      pick = null;
      setOpen(null);
      setHanded(0);
      options.board.setReach(null);
      options.board.setDraft(null);
      options.board.setPlaced([]);
    },
    /** The Unit whose path is open, as a signal. */
    open,
    formation,
    setFormation(mode: Formation) {
      if (mode === formation()) return;
      setFormation(mode);
      // Another mode starts over: the hand placements were made for the one before.
      reset(mode);
    },
    /** How many Models were put by hand. */
    handed,
    /** Drops the Models placed by hand (Keep shape keeps its shape). */
    reset: () => reset(),
    /** Another path kind, keeping the end and the hand placements; false if it cannot. */
    rekind(unit: number, kind: PathKind): boolean {
      if (pick === null || pick.unit !== unit || pick.end === null || pick.stuck !== null) {
        return false;
      }
      if (pick.kind === kind || !isSwap(pick.kind) || !isSwap(kind)) return false;
      pick.kind = kind;
      stageEnd(pick.end);
      return true;
    },
    draggable: (unit: Unit) => pick?.unit === unit.id,
    /** The Model the turn controls would turn is not round. */
    turnable: turnableNow,
    /**
     * Turns the Leading Model, or the Model last put down by hand, `step` (R-192). With no end
     * picked yet the turn is in place: a zero-length move, which only a Base that is not round
     * can make. False where there is nothing to turn.
     */
    turn(step: number): boolean {
      if (pick === null || !turnableNow()) return false;
      const focus = pick.focus;
      if (focus === null) pick.facing = turned(endFacing(), step);
      else {
        const was = pick.hands.find((hand) => hand.model === focus);
        if (was === undefined) return false;
        const facing = turned(was.facing ?? endFacing(), step);
        pick.hands = pick.hands.map((hand) => (hand === was ? { ...hand, facing } : hand));
      }
      reach();
      const end = pick.end ?? modelOf(pick.leader)?.position ?? null;
      if (end !== null) stageEnd(end);
      return true;
    },
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      if (pick === null || pick.unit !== unit) return;
      // After an end, any Model but the Leading Model is put down by hand.
      const by_hand = pick.leader !== leading_model && pick.end !== null && pick.stuck === null;
      if (by_hand) return place(phase, leading_model, to);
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
      stageEnd(to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (pick === null) return false;
      const staged =
        pick.end === null ? null : { unit: pick.unit, leader: pick.leader, to: pick.end };
      // The first click on the ghost is half of a double: it does not nudge the end.
      if (staged !== null && onGhost(options.view(), staged, world)) return true;
      pick.focus = null;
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
      const { manual, manual_facings } = current.value;
      // Facings go only where the player turned a Model by hand; else they follow the leader.
      if (!pick.hands.some((hand) => hand.facing !== undefined)) {
        return { ...staged, followers: manual };
      }
      return { ...staged, followers: manual, follower_facings: manual_facings };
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
function moveOf({ unit, kind, leader, distance, targets, facing }: Pick, to: Point): Move {
  const charge_targets = targets ?? [];
  const waypoints = null;
  const ability = null;
  const rest = { waypoints, distance, charge_targets, ability, facing };
  return { kind: move_kinds[kind], unit, leader, to, ...rest };
}

const isSwap = (kind: Pick["kind"]) => kind === "move" || kind === "run";

const offsetBy = (end: Point, by: Point): Point => ({ x: end.x + by.x, y: end.y + by.y });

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
  const base = byId(view.units, staged.unit)?.models[staged.leader]?.base;
  const radius = base === undefined ? 0 : baseReach(base);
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
    facing: null,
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
