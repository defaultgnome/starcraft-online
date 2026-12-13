// Where a path's Models go: whole units on the map, Keep shape, and the ghost a tap points at.
import { byId } from "../../data/ids";
import type { GameView, Point } from "../../gen/engine";
import type { HandPlaced } from "../board/board-queries";
import { baseReach } from "../board/base-shape";

/** Soft limit: world units around the ghost's Base that still count as pointing at it. */
const ghost_slop_world = 40;

export const offsetBy = (end: Point, by: Point): Point => ({ x: end.x + by.x, y: end.y + by.y });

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

/** A tapped place as the engine takes it: whole units, on the map. */
export function onMap(view: { map: GameView["map"] }, world: Point): Point {
  const { width, height } = view.map;
  const within = (value: number, max: number) => Math.min(Math.max(Math.round(value), 0), max);
  return { x: within(world.x, width), y: within(world.y, height) };
}
