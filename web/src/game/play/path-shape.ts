// Where a path's Models go: whole units on the map, Keep shape, and the ghost a tap points at.
import type { GameView, Point } from "../../gen/engine";
import type { HandPlaced } from "../board/board-queries";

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

/** A tapped place as the engine takes it: whole units, on the map. */
export function onMap(view: { map: GameView["map"] }, world: Point): Point {
  const { width, height } = view.map;
  const within = (value: number, max: number) => Math.min(Math.max(Math.round(value), 0), max);
  return { x: within(world.x, width), y: within(world.y, height) };
}
