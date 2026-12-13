// The open path pick: which Unit's path is being picked, and staging its end.
import { createSignal } from "solid-js";
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { GameView, Point } from "../../gen/engine";
import type { HandPlaced } from "../board/board-queries";
import type { BoardModel } from "../board/board-state";
import { moveOf } from "./path-answer";
import { keptShape, offsetBy, onMap } from "./path-shape";
import type { PathKind, Staged } from "./staged";
import { turnable } from "./turn";

/**
 * Soft limit: the longest reach `moveReach` is asked to shade, in world units. A longer Charge
 * Roll is shaded only this far; its end is still previewed and checked at the full distance.
 */
const reach_distance_world_max = 3000;

export interface PathPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

export interface PathPick {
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

/** How the Models after the Leading Model are placed. Session-only, like the board's tools. */
export type Formation = "auto" | "keep";
const [formation, setFormation] = createSignal<Formation>("auto");
export { formation, setFormation };

export type PathStage = ReturnType<typeof createPathStage>;

export function createPathStage(options: PathPickOptions) {
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let pick: PathPick | null = null;
  // Beside it, for the Formation control: the Unit whose path is open.
  const [open, setOpen] = createSignal<number | null>(null, { ownedWrite: true });
  // How many Models the player put by hand (not Keep shape's), for the Reset chip.
  const [handed, setHanded] = createSignal(0, { ownedWrite: true });

  const stageEnd = (to: Point, mode: Formation = formation()) => {
    if (pick === null) return;
    const placed = layout(options.view(), pick, to, mode);
    pick.end = to;
    pick.placed = placed;
    setHanded(pick.hands.length);
    const { unit, kind, leader, facing } = pick;
    options.board.setDraft(moveOf(pick, to));
    options.board.setPlaced(placed);
    const faced = facing === null ? {} : { facing };
    options.stage({ kind, unit, leader, to, ...faced });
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
  const begin = (next: PathPick) => {
    pick = next;
    setOpen(next.unit);
    setHanded(0);
    reach();
    // The reach shows no end, so staying is staged at once; another end can still be aimed.
    if (next.stuck !== null) stageEnd(next.stuck);
  };
  const drop = () => {
    pick = null;
    setOpen(null);
    setHanded(0);
    options.board.setReach(null);
    options.board.setDraft(null);
    options.board.setPlaced([]);
  };

  return {
    options,
    current: () => pick,
    open,
    handed,
    stageEnd,
    reach,
    modelOf,
    turnable: turnableNow,
    endFacing,
    begin,
    drop,
  };
}

// The hands go with the end, and Keep shape is rebuilt from the start, so an edge clamp never
// bends what comes back.
function layout(view: GameView, pick: PathPick, to: Point, mode: Formation): HandPlaced[] {
  const placed = pick.hands.map(({ model, by, facing }) => {
    const at = onMap(view, offsetBy(to, by));
    return facing === undefined ? { model, at } : { model, at, facing };
  });
  if (mode !== "keep") return placed;
  const starts = byId(view.units, pick.unit)?.models.map((m) => m.position) ?? [];
  return keptShape(starts, pick.leader, to, placed, view);
}
