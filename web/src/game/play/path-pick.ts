// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
import { createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { GameView, Move, Point, Unit } from "../../gen/engine";
import { deployedUnits } from "../board/battlefield";
import { type HandPlaced, previewOf as askPreview } from "../board/board-queries";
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
  /** The way the Leading Model ends facing (R-192); null keeps its facing. */
  facing: number | null;
  /** The hand-placed Model the turn controls turn; null: the Leading Model. */
  focus: number | null;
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
  // Bumped as a pick opens or closes, which the plain value cannot say.
  const [opened, setOpened] = createSignal(0, { ownedWrite: true });
  const bump = () => setOpened((count) => count + 1);

  const stageEnd = (to: Point, placed: HandPlaced[] = []) => {
    if (pick === null) return;
    pick.end = to;
    pick.placed = placed;
    const { unit, kind, leader, distance, targets, facing } = pick;
    const move = {
      unit,
      leader,
      to,
      waypoints: null,
      distance,
      charge_targets: targets ?? [],
      ability: null,
      facing,
    };
    options.board.setDraft(move);
    options.board.setPlaced(placed);
    const faced = facing === null ? {} : { facing };
    options.stage({ kind, unit, leader, to, ...faced, ...handFollowers(options, move, placed) });
  };
  const reach = () => {
    if (pick === null) return;
    const { unit, leader, distance, facing } = pick;
    const shown = distance === null ? null : Math.min(distance, reach_distance_world_max);
    options.board.setReach({ unit, leader, distance: shown, facing });
  };
  const modelOf = (index: number) =>
    options.view().units.find((other) => other.id === pick?.unit)?.models[index];
  const turnableNow = () => {
    opened();
    const model = pick === null ? undefined : modelOf(pick.focus ?? pick.leader);
    return model !== undefined && turnable(model.base);
  };
  // The way the leader would end: the one picked, else the one it has.
  const endFacing = () => pick?.facing ?? modelOf(pick?.leader ?? 0)?.facing ?? 0;
  // The models a drag may place by hand: those the engine cannot place, and those already put.
  const trailing = (): number[] => {
    const answer = options.board.preview();
    const same = answer.kind === "ok" && answer.value.move.unit === pick?.unit;
    const lost = answer.kind === "ok" && same ? answer.value.lost : [];
    return [...lost, ...(pick?.placed ?? []).map((hand) => hand.model)];
  };
  const place = (phase: LeadingModelDrag["phase"], model: number, at: Point) => {
    if (pick === null || pick.end === null) return;
    const old = pick.placed.find((hand) => hand.model === model);
    const others = pick.placed.filter((hand) => hand.model !== model);
    pick.focus = phase === "cancel" ? null : model;
    const hand = old?.facing === undefined ? { model, at } : { model, at, facing: old.facing };
    stageEnd(pick.end, phase === "cancel" ? others : [...others, hand]);
  };
  const begin = (next: Pick) => {
    pick = next;
    bump();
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
      facing: null,
      focus: null,
    });
  };

  return {
    start,
    startCharge(unit: number, distance: number, { leader, targets }: Declared) {
      // The engine drops a target that has left the battlefield; its preview would refuse one.
      const standing = new Set(deployedUnits(options.view().units).map((other) => other.id));
      const kept = targets?.filter((target) => standing.has(target)) ?? null;
      begin({
        unit,
        kind: "charge_move",
        leader,
        stuck: null,
        distance,
        targets: kept,
        end: null,
        placed: [],
        facing: null,
        focus: null,
      });
    },
    drop() {
      pick = null;
      bump();
      options.board.setReach(null);
      options.board.setDraft(null);
      options.board.setPlaced([]);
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
      const index = pick.focus ?? pick.leader;
      if (pick.focus === null) pick.facing = turned(endFacing(), step);
      else {
        const was = pick.placed.find((hand) => hand.model === index);
        if (was === undefined) return false;
        const facing = turned(was.facing ?? endFacing(), step);
        pick.placed = pick.placed.map((hand) => (hand === was ? { ...hand, facing } : hand));
      }
      reach();
      const end = pick.end ?? modelOf(pick.leader)?.position ?? null;
      if (end !== null) stageEnd(end, pick.placed);
      return true;
    },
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
      if (pick !== null) pick.focus = null;
      stageEnd(to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (pick === null) return false;
      pick.focus = null;
      stageEnd(onMap(options.view(), world));
      return true;
    },
    /** What the board's engine answer says of a staged path. */
    preview(staged: PathStaged): Preview {
      const blind = pick?.kind === "charge_move" && pick.targets === null;
      const found = previewOf(staged, options.board, pick?.stuck ?? null, blind);
      return blind ? { ...found, lines: [...found.lines, unknown_declaration] } : found;
    },
  };
}

type PathStaged = Extract<Staged, { kind: PathKind | "charge_move" }>;

/** A tapped place as the engine takes it: whole units, on the map. */
export function onMap(view: GameView, world: Point): Point {
  const { width, height } = view.map;
  const within = (value: number, max: number) => Math.min(Math.max(Math.round(value), 0), max);
  return { x: within(world.x, width), y: within(world.y, height) };
}

// No cell of the reach is an end. The engine has the last word and may still refuse.
function stuckAt(options: PathPickOptions, unit: number, leader: number): Point | null {
  const engine = options.engine();
  const view = options.view();
  const at = view.units.find((other) => other.id === unit)?.models[leader]?.position;
  if (engine === null || at === undefined) return null;
  const reach = engine.moveReach(view, { unit, leader, distance: null, facing: null });
  return "ok" in reach && !reach.ok.cells.includes("#") ? at : null;
}

// `blind`: a Charge move whose declaration was not heard, so only the engine can refuse it.
function previewOf(
  staged: PathStaged,
  board: BoardModel,
  stuck: Point | null,
  blind: boolean,
): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, lost, hand_problem } = answer.value;
  const { unit, leader, to } = staged;
  const same_end = move.to.x === to.x && move.to.y === to.y;
  // An answer about an earlier drag frame says nothing of this one.
  if (move.unit !== unit || move.leader !== leader || !same_end) {
    return { ...not_ready, lines: [] };
  }
  const stays = stuck !== null && to.x === stuck.x && to.y === stuck.y;
  if (stays && check.problem === "end_illegal") {
    const lines = ["Disengage fails: there is no way out."];
    return { lines, ready: true, lost: [leader], failed: true };
  }
  const label = staged.kind === "charge_move" ? action_labels.charge : action_labels[staged.kind];
  const lines = [`${label} ${inchLabel(check.length)}`];
  // The blind preview judges a plain Move, which refuses every Engaged end.
  if (blind && check.problem === "end_illegal") return { lines, ready: true, lost };
  if (check.problem !== null) {
    const refused = [...lines, problem_words[check.problem]];
    return { lines: refused, ready: blind, lost: blind ? lost : [] };
  }
  if (hand_problem !== null) {
    // Still sendable: the player may accept the removal instead of placing again.
    return { lines: [...lines, hand_words[hand_problem]], ready: true, lost };
  }
  return { lines, ready: true, lost };
}

// What `Command.followers` carries: the hand placement, once the engine takes all of it.
function handFollowers(
  options: PathPickOptions,
  move: Move,
  placed: HandPlaced[],
): { followers?: Point[]; follower_facings?: number[] } {
  if (placed.length === 0) return {};
  const answer = askPreview(options.engine(), options.view(), move, placed);
  if (answer.kind !== "ok" || answer.value.manual.length === 0) return {};
  const { manual, manual_facings } = answer.value;
  // Facings go only where the player turned a Model by hand; else they follow the leader.
  if (!placed.some((hand) => hand.facing !== undefined)) return { followers: manual };
  return { followers: manual, follower_facings: manual_facings };
}
