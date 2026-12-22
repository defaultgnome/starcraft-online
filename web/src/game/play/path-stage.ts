// The open path pick: which Unit's path is being picked, and staging its end.
import { createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { AbilityId, Deploying, GameView, Point, Reach } from "../../gen/engine";
import type { HandPlaced } from "../board/board-queries";
import { judgedEnd } from "../board/board-queries";
import type { BoardModel } from "../board/board-state";
import { moveOf } from "./path-answer";
import { followerAim } from "./path-place";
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
  /** A Unit of one Model is never "down": it stays aimed by taps, with its shading (arrivals). */
  lone?: boolean;
}

export interface PathPick {
  unit: number;
  kind: PathKind | "charge_move" | "close_ranks";
  leader: number;
  /** Where a Leading Model with no way out stays, to Disengage and fail (R-063); else `null`. */
  stuck: Point | null;
  /** The roll of a Charge move; null where the Unit's Speed rules. */
  distance: number | null;
  targets: number[] | null;
  /** The player said which Model leads; until then any may, and the reach is all of theirs. */
  chosen: boolean;
  /** The Leading Model is down on a legal end: taps and drags now place the other Models. */
  committed: boolean;
  /** The Follower the next tap places; null: the next one not placed yet. */
  selected: number | null;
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
  /** The Unit is coming in from Reserves by this way: the move is its Deploy. */
  deploy: Deploying | null;
  /** The ability whose rule judges the path (a SUMMON, a PLACE, an answer); null for a Move. */
  ability: AbilityId | null;
}

/** The engine places the other Models (the hands go over its spots): a Deploy or an ability. */
export const spotted = (pick: PathPick) => pick.deploy !== null || pick.ability !== null;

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

  const showReach = reachShown(options.board);
  const stageEnd = (asked: Point, { mode = formation(), commit = false, held = false } = {}) => {
    if (pick === null) return;
    const found = judgedAt(options, pick, asked, held);
    const to = found.to;
    const placed = layout(options, pick, to, mode);
    // A Close Ranks' Followers are the engine's to place: every tap re-aims the Leading Model.
    const ranks = pick.kind === "close_ranks";
    const alone =
      options.lone === true && (options.board.unitOf(pick.unit)?.models.length ?? 0) < 2;
    const down = (commit || pick.committed) && found.legal && pick.stuck === null;
    pick.committed = !ranks && !alone && down;
    pick.end = to;
    pick.placed = placed;
    setHanded(pick.hands.length);
    options.board.setDraft(moveOf(pick, to), pick.deploy);
    options.board.setPlaced(placed);
    options.stage(stagedOf(pick, to));
    reach();
  };
  const reach = () => {
    if (pick === null) return;
    const moved = pick.committed;
    // A Deploy's Leading Model shading is the entry pick's: it asks the engine for it apart.
    if (pick.deploy === null) showReach(moved ? null : reachFor(pick));
    options.board.setFollowerAim(moved ? followerAim(options, pick) : null);
  };
  const modelOf = (index: number) => options.board.unitOf(pick?.unit ?? -1)?.models[index];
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
    showReach(null, true);
    options.board.setFollowerAim(null);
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

function judgedAt(options: PathPickOptions, pick: PathPick, asked: Point, held: boolean) {
  const move = moveOf(pick, asked);
  return judgedEnd(options.engine(), options.view(), move, held, pick.deploy);
}

/** The Staged Action for `pick` ending at `to`: its Deploy, or its path. */
function stagedOf({ unit, kind, leader, facing, deploy }: PathPick, to: Point): Staged {
  const faced = facing === null ? {} : { facing };
  if (deploy === null) return { kind, unit, leader, to, ...faced } as Staged;
  const via = "entry_edge" in deploy.via ? {} : { via: deploy.via };
  return { kind: "deploy", unit, leader, to, from: deploy.from, ...faced, ...via };
}

export function reachFor({
  kind,
  unit,
  leader,
  distance,
  facing,
  chosen,
  ability,
  targets,
}: PathPick): Reach {
  const shown = distance === null ? null : Math.min(distance, reach_distance_world_max);
  const any = chosen ? leader : null;
  const close_ranks = kind === "close_ranks";
  // A blind Charge (targets unknown here) shades as a Move; Confirm judges the targets.
  const charge_targets = kind === "charge_move" ? (targets ?? []) : [];
  return { unit, leader: any, distance: shown, facing, ability, close_ranks, charge_targets };
}

// The board is asked for a reach only when it changes: the engine shades it anew each time.
function reachShown(board: BoardModel) {
  let shown = "null";
  return (next: Reach | null, always = false) => {
    const key = JSON.stringify(next);
    if (key === shown && !always) return;
    shown = key;
    board.setReach(next);
  };
}

// The hands go with the end, and Keep shape is rebuilt from the start, so an edge clamp never
// bends what comes back.
function layout(
  { view, board }: PathPickOptions,
  pick: PathPick,
  to: Point,
  mode: Formation,
): HandPlaced[] {
  // ponytail: no hand placement for a Close Ranks (the follower previews do not judge pinned
  // Models or Engagement kept); add when asked.
  if (pick.kind === "close_ranks") return [];
  const placed = pick.hands.map(({ model, by, facing }) => {
    const at = onMap(view(), offsetBy(to, by));
    return facing === undefined ? { model, at } : { model, at, facing };
  });
  // A Deploy or an ability has nothing to keep or stand: the engine sets the rest, the hands go
  // over it.
  // ponytail: no Keep shape for these (nothing to keep); add if asked.
  if (spotted(pick)) return placed;
  const starts = board.unitOf(pick.unit)?.models.map((m) => m.position) ?? [];
  if (mode === "keep") return keptShape(starts, pick.leader, to, placed, view());
  // A Charge's Followers are placed for the player; in other moves they stand until moved.
  if (pick.kind === "charge_move" || pick.stuck !== null) return placed;
  const stood = starts.flatMap((at, model) =>
    model === pick.leader || placed.some((hand) => hand.model === model) ? [] : [{ model, at }],
  );
  return [...placed, ...stood];
}
