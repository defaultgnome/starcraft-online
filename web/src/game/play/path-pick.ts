// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
import type { Engine } from "../../engine/engine";
import type { GameView, Point, Unit } from "../../gen/engine";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, problem_words } from "./action-words";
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
}

/** The longest reach `moveReach` is asked to shade, in world units. */
const reach_distance_max = 3000;

const unknown_targets = "The declared targets are not known here; Confirm checks them.";

export function createPathPick(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: Pick | null = null;

  const stageEnd = (to: Point) => {
    if (pick === null) return;
    const { unit, kind, leader, distance, targets } = pick;
    const move = { unit, leader, to, waypoints: null, distance, charge_targets: targets ?? [] };
    options.board.setDraft(move);
    options.stage({ kind, unit, leader, to });
  };
  const begin = (next: Pick) => {
    pick = next;
    const { unit, leader, distance } = next;
    const reach = distance === null ? null : Math.min(distance, reach_distance_max);
    options.board.setReach({ unit, leader, distance: reach });
    // The reach shows no end, so staying is staged at once; another end can still be aimed.
    if (next.stuck !== null) stageEnd(next.stuck);
  };
  const start = (unit: number, kind: PathKind, leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    begin({ unit, kind, leader, stuck, distance: null, targets: [] });
  };

  return {
    start,
    startCharge(unit: number, distance: number, { leader, targets }: Declared) {
      begin({ unit, kind: "charge_move", leader, stuck: null, distance, targets });
    },
    drop() {
      pick = null;
      options.board.setReach(null);
      options.board.setDraft(null);
    },
    draggable: (unit: Unit) => pick?.unit === unit.id,
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      if (pick === null || pick.unit !== unit) return;
      if (phase === "cancel") {
        options.board.setDraft(null);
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
      const found = previewOf(staged, options.board, pick?.stuck ?? null);
      if (pick?.kind !== "charge_move" || pick.targets !== null) return found;
      return { ...found, lines: [...found.lines, unknown_targets] };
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
  const reach = engine.moveReach(view, { unit, leader, distance: null });
  return "ok" in reach && !reach.ok.cells.includes("#") ? at : null;
}

function previewOf(staged: PathStaged, board: BoardModel, stuck: Point | null): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, lost } = answer.value;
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
  if (check.problem !== null) {
    return { ...not_ready, lines: [...lines, problem_words[check.problem]] };
  }
  return { lines, ready: true, lost };
}
