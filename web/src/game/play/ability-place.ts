// The Models after the Leading Model of an ability's move or PLACE, once it is down: a tap places
// one, Auto coherency places them all, and the engine places what is left. A tap on the Leading
// Model's ghost takes it back up.
import { byId } from "../../data/ids";
import type { HandPlaced } from "../../engine/engine";
import type { GameView, Move, Point } from "../../gen/engine";
import { toast } from "../../ui/toast";
import { baseReach } from "../board/base-shape";
import { type FollowerAim, judgedEnd, previewOf } from "../board/board-queries";
import { tap_slop_world } from "../board/hit";
import { type Draft, type Edit, moveOf } from "./ability-draft";
import type { AbilityPickOptions } from "./ability-pick";
import { openSpot } from "./path-place";
import { onMap } from "./path-shape";
import type { Staged } from "./staged";

type PlaceOptions = Pick<AbilityPickOptions, "view" | "engine" | "board">;

const without = (placed: HandPlaced[], model: number) =>
  placed.filter((other) => other.model !== model);

const leaderOf = (view: GameView, move: Pick<Move, "unit" | "leader">) =>
  byId(view.units, move.unit)?.models[move.leader];

/** The Leading Model's end is where it stands: it has only been named, not put down. */
export function standsStill(view: GameView, move: Pick<Move, "unit" | "leader" | "to">): boolean {
  const stood = leaderOf(view, move)?.position;
  return stood !== undefined && stood.x === move.to.x && stood.y === move.to.y;
}

/**
 * The move whose Followers may be placed: its Leading Model is down on a legal end.
 */
export function downMove(options: PlaceOptions, draft: Draft | null): Move | null {
  if (draft === null || draft.aim !== "path") return null;
  const view = options.view();
  const move = moveOf(view, draft);
  if (move === null || (byId(view.units, move.unit)?.models.length ?? 0) < 2) return null;
  if (standsStill(view, move)) return null;
  // Held: a Leading Model dragged over an illegal end is not down yet.
  return judgedEnd(options.engine(), view, move, true).legal ? move : null;
}

/** The next Follower to place: the first one not placed, else the one placed longest ago. */
export function followerAim(view: GameView, move: Move, placed: HandPlaced[]): FollowerAim {
  const count = byId(view.units, move.unit)?.models.length ?? 0;
  const waiting = Array.from({ length: count }, (_, model) => model).find(
    (model) => model !== move.leader && !placed.some((other) => other.model === model),
  );
  const model = waiting ?? placed[0]?.model ?? 0;
  return { move, placed: without(placed, model), model };
}

/** `placed` with `model` put on the spot it may stand on nearest `world`, or `held` right there. */
export function putFollower(
  options: PlaceOptions,
  { move, placed, model }: FollowerAim,
  world: Point,
  held = false,
): HandPlaced[] {
  const others = without(placed, model);
  const aim = { move, placed: others, model };
  const at = held ? onMap(options.view(), world) : openSpot(options, aim, world);
  return [...others, { model, at }];
}

/** A tap with the Leading Model down: the next Follower, or on its ghost, the Leading Model up. */
export function tapDown(
  options: PlaceOptions,
  { move, placed }: { move: Move; placed: HandPlaced[] },
  world: Point,
): Edit {
  const view = options.view();
  const leader = leaderOf(view, move);
  const away = Math.hypot(world.x - move.to.x, world.y - move.to.y);
  if (leader !== undefined && away <= baseReach(leader.base) + tap_slop_world) {
    return { path: { leader: move.leader, to: leader.position } };
  }
  return { placed: putFollower(options, followerAim(view, move, placed), world) };
}

/** Every Follower In Coherency, keeping those that already are; null where the engine refuses. */
export function cohered(options: PlaceOptions, move: Move, placed: HandPlaced[]) {
  const found = options.engine()?.autoCoherency(options.view(), move, placed);
  if (found === undefined) return null;
  if ("failure" in found) {
    toast(found.failure, "error");
    return null;
  }
  const spots = found.ok.spots.flatMap(({ model, at }) => (at === null ? [] : [{ model, at }]));
  return { placed: spots, all: found.ok.in_coherency };
}

/** The staged use with every Follower where the player has it, once the engine takes them all. */
export function withFollowers(options: PlaceOptions, draft: Draft | null, staged: Staged): Staged {
  if (draft === null || draft.placed.length === 0) return staged;
  if (staged.kind !== "use_ability" || staged.path === null) return staged;
  const view = options.view();
  const found = previewOf(options.engine(), view, moveOf(view, draft), draft.placed);
  if (found.kind !== "ok" || found.value.hand_problem !== null) return staged;
  const { manual } = found.value;
  if (manual.length === 0) return staged;
  return { ...staged, path: { ...staged.path, followers: manual } };
}
