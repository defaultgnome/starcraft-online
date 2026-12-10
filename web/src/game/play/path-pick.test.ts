import { expect, it } from "vitest";
import type { GameView } from "../../gen/engine";
import { unitAt } from "../board/test-units";
import { keptShape, onGhost, shifted } from "./path-pick";

const map = { map: { width: 1000, height: 1000 } } as unknown as GameView;

it("shifts hand placements with the end", () => {
  const placed = [{ model: 1, at: { x: 300, y: 300 } }];
  expect(shifted(placed, { x: 200, y: 200 }, { x: 250, y: 180 }, map)).toEqual([
    { model: 1, at: { x: 350, y: 280 } },
  ]);
});

it("keeps the shape: each follower at its start plus the leader's offset", () => {
  const starts = [
    { x: 100, y: 100 },
    { x: 160, y: 100 },
    { x: 100, y: 160 },
  ];
  expect(keptShape(starts, 0, { x: 400, y: 400 }, [], map)).toEqual([
    { model: 1, at: { x: 460, y: 400 } },
    { model: 2, at: { x: 400, y: 460 } },
  ]);
  // Another Leading Model: the offsets are its own.
  expect(keptShape(starts, 2, { x: 400, y: 400 }, [], map)[0]).toEqual({
    model: 0,
    at: { x: 400, y: 340 },
  });
});

it("keeps hand placements over the shape", () => {
  const starts = [
    { x: 100, y: 100 },
    { x: 160, y: 100 },
    { x: 100, y: 160 },
  ];
  const hand = { model: 1, at: { x: 10, y: 20 } };
  expect(keptShape(starts, 0, { x: 400, y: 400 }, [hand], map)).toEqual([
    hand,
    { model: 2, at: { x: 400, y: 460 } },
  ]);
});

it("clamps a kept shape to the map", () => {
  const starts = [
    { x: 100, y: 100 },
    { x: 160, y: 100 },
  ];
  expect(keptShape(starts, 0, { x: 990, y: 990 }, [], map)).toEqual([
    { model: 1, at: { x: 1000, y: 990 } },
  ]);
});

it("finds a tap on the staged ghost", () => {
  const view = { units: [unitAt(5, [[0, 0]])] } as unknown as GameView;
  const staged = { unit: 5, leader: 0, to: { x: 600, y: 600 } };
  expect(onGhost(view, staged, { x: 640, y: 600 })).toBe(true);
  expect(onGhost(view, staged, { x: 800, y: 600 })).toBe(false);
});
