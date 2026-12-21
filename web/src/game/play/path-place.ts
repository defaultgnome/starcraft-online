// The Models after the Leading Model, once it is down (#79): a tap places or selects one, and
// Auto coherency places the rest.
import type { Point, Shading } from "../../gen/engine";
import { toast } from "../../ui/toast";
import { baseReach } from "../board/base-shape";
import type { FollowerAim } from "../board/board-queries";
import type { LeadingModelDrag } from "../board/board-state";
import { tap_slop_world } from "../board/hit";
import { moveOf } from "./path-answer";
import { offsetBy, onMap } from "./path-shape";
import type { PathPick, PathStage } from "./path-stage";

/** The Follower the next tap places: the selected one, else the first not placed, else again. */
function nextFollower({ board }: Pick<PathStage["options"], "board">, pick: PathPick) {
  if (pick.selected !== null) return pick.selected;
  const count = board.unitOf(pick.unit)?.models.length ?? 0;
  for (let model = 0; model < count; model++) {
    if (model !== pick.leader && !pick.hands.some((hand) => hand.model === model)) return model;
  }
  // The hands are in the order they were put down.
  return pick.hands[0]?.model ?? null;
}

/** Where the next Follower may go, for the board to shade; null for a lone Model. */
export function followerAim(
  options: Pick<PathStage["options"], "board">,
  pick: PathPick,
  model = nextFollower(options, pick),
): FollowerAim | null {
  if (model === null || pick.end === null) return null;
  // Only what was put down is in the way: a Model still standing is yet to move.
  const placed = pick.placed.filter(
    (p) => p.model !== model && pick.hands.some((hand) => hand.model === p.model),
  );
  const deploy = pick.deploy === null ? {} : { deploy: pick.deploy };
  return { move: moveOf(pick, pick.end), ...deploy, placed, model };
}

/** `at`, moved to the nearest spot the Follower may stand on, if the engine knows of one. */
export function openSpot(
  { view, engine }: Pick<PathStage["options"], "view" | "engine">,
  { move, placed, model, deploy }: FollowerAim,
  at: Point,
): Point {
  const asked = onMap(view(), at);
  const found = engine()?.followerReach(view(), move, placed, model, deploy);
  if (!found || "failure" in found) return asked;
  return nearestOpen(found.ok, asked) ?? asked;
}

export function snapFollower(stage: PathStage, model: number, at: Point): Point {
  const pick = stage.current();
  const aim = pick === null ? null : followerAim(stage.options, pick, model);
  return aim === null ? onMap(stage.options.view(), at) : openSpot(stage.options, aim, at);
}

export function putDown(stage: PathStage, model: number, at: Point): void {
  const pick = stage.current();
  if (pick === null || pick.end === null) return;
  const old = pick.hands.find((hand) => hand.model === model);
  const others = pick.hands.filter((hand) => hand.model !== model);
  const by = { x: at.x - pick.end.x, y: at.y - pick.end.y };
  const hand = old?.facing === undefined ? { model, by } : { model, by, facing: old.facing };
  pick.hands = [...others, hand];
  pick.focus = model;
  pick.selected = null;
  stage.stageEnd(pick.end);
}

/**
 * A Follower dragged, with the Leading Model down. Under the drag it stays where it is held, red
 * where illegal; it snaps on release (#89); a cancelled drag drops its hand placement.
 */
export function dragFollower(
  stage: PathStage,
  phase: LeadingModelDrag["phase"],
  model: number,
  at: Point,
): void {
  const pick = stage.current();
  if (pick === null || pick.end === null) return;
  if (phase === "move") {
    putDown(stage, model, onMap(stage.options.view(), at));
  } else if (phase === "end") {
    putDown(stage, model, snapFollower(stage, model, at));
  } else {
    pick.hands = pick.hands.filter((hand) => hand.model !== model);
    pick.focus = null;
    stage.stageEnd(pick.end);
  }
}

/** A tap with the Leading Model down: on a Model it selects it, elsewhere it places one. */
export function tapPlace(stage: PathStage, world: Point): boolean {
  const pick = stage.current();
  if (pick === null) return false;
  const tapped = ghostAt(stage, pick, world);
  if (tapped !== null) {
    // The Leading Model stays; a tap on it hands the turn controls back to it.
    pick.selected = tapped === pick.leader ? null : tapped;
    pick.focus = pick.selected;
    stage.reach();
    return true;
  }
  const model = nextFollower(stage.options, pick);
  if (model !== null) putDown(stage, model, snapFollower(stage, model, world));
  return true;
}

/**
 * Every Follower In Coherency, keeping those that already are. True if all fit; the placements
 * are the player's to change either way.
 */
export function autoCoherency(stage: PathStage): boolean {
  const { view, engine } = stage.options;
  const pick = stage.current();
  if (pick === null || !pick.committed || pick.end === null) return false;
  const end = pick.end;
  const deploy = pick.deploy ?? undefined;
  const found = engine()?.autoCoherency(view(), moveOf(pick, end), pick.placed, deploy);
  if (found === undefined) return false;
  if ("failure" in found) {
    toast(found.failure, "error");
    return false;
  }
  const hands = found.ok.spots.flatMap(({ model, at }) => {
    if (at === null) return pick.hands.filter((hand) => hand.model === model);
    const facing = pick.hands.find((hand) => hand.model === model)?.facing;
    const by = offsetBy(at, { x: -end.x, y: -end.y });
    return [facing === undefined ? { model, by } : { model, by, facing }];
  });
  pick.hands = hands;
  pick.focus = null;
  pick.selected = null;
  stage.stageEnd(end);
  return found.ok.in_coherency;
}

/** The Model of the pick whose ghost is nearest `world`, within a tap's slop of its Base. */
function ghostAt(stage: PathStage, pick: PathPick, world: Point): number | null {
  const models = stage.options.board.unitOf(pick.unit)?.models ?? [];
  let best: number | null = null;
  let nearest = Number.POSITIVE_INFINITY;
  for (const [index, { base }] of models.entries()) {
    const at = index === pick.leader ? pick.end : followerGhost(stage, pick, index);
    if (at === null) continue;
    const away = Math.hypot(world.x - at.x, world.y - at.y);
    if (away <= baseReach(base) + tap_slop_world && away < nearest) {
      best = index;
      nearest = away;
    }
  }
  return best;
}

// Where a Follower is drawn: where it was put, else where the engine would set it (a Charge).
function followerGhost(stage: PathStage, pick: PathPick, model: number): Point | null {
  const put = pick.placed.find((each) => each.model === model);
  if (put !== undefined) return put.at;
  const answer = stage.options.board.preview();
  if (answer.kind !== "ok") return null;
  return answer.value.followers.find((spot) => spot.model === model)?.at ?? null;
}

/** The centre of the shaded cell nearest `at`; null where none is shaded. */
export function nearestOpen({ first, step, columns, cells }: Shading, at: Point): Point | null {
  let best: Point | null = null;
  let away = Number.POSITIVE_INFINITY;
  for (let index = 0; index < cells.length; index++) {
    if (cells[index] !== "#") continue;
    const x = first.x + (index % columns) * step;
    const y = first.y + Math.floor(index / columns) * step;
    const distance = Math.hypot(at.x - x, at.y - y);
    if (distance < away) {
      best = { x, y };
      away = distance;
    }
  }
  return best;
}
