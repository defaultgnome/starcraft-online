// The path being picked for a Move, Run or Disengage: its Leading Model, its end, its preview.
import type { Engine } from "../../engine/engine";
import type { GameView, Point, Unit } from "../../gen/engine";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, problem_words } from "./action-words";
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
  kind: PathKind;
  leader: number;
  /** Where a Leading Model with no way out stays, to Disengage and fail (R-063); else `null`. */
  stuck: Point | null;
}

export function createPathPick(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: Pick | null = null;

  const stageEnd = (to: Point) => {
    if (pick === null) return;
    const { unit, kind, leader } = pick;
    const move = { unit, leader, to, waypoints: null, distance: null, charge_targets: [] };
    options.board.setDraft(move);
    options.stage({ kind, unit, leader, to });
  };
  const start = (unit: number, kind: PathKind, leader: number) => {
    const stuck = kind === "disengage" ? stuckAt(options, unit, leader) : null;
    pick = { unit, kind, leader, stuck };
    options.board.setReach({ unit, leader, distance: null });
    // The reach shows no end, so staying is staged at once; another end can still be aimed.
    if (stuck !== null) stageEnd(stuck);
  };

  return {
    start,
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
      if (pick.leader !== leading_model) start(unit, pick.kind, leading_model);
      stageEnd(to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (pick === null) return false;
      stageEnd(onMap(options.view(), world));
      return true;
    },
    /** What the board's engine answer says of a staged path. */
    preview: (staged: Staged & { kind: PathKind }): Preview =>
      previewOf(staged, options.board, pick?.stuck ?? null),
  };
}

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

function previewOf(
  staged: Staged & { kind: PathKind },
  board: BoardModel,
  stuck: Point | null,
): Preview {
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
  const lines = [`${action_labels[staged.kind]} ${inchLabel(check.length)}`];
  if (check.problem !== null) {
    return { ...not_ready, lines: [...lines, problem_words[check.problem]] };
  }
  return { lines, ready: true, lost };
}
