import { expect, test } from "vitest";
import type { GameView, Terrain } from "../../gen/engine";
import { terrain_stack_depth_max } from "../../gen/limits";
import {
  deployedUnits,
  effectiveSize,
  markersShown,
  terrainAt,
  terrainInDrawOrder,
} from "./battlefield";
import { terrainTooltipOf } from "./highlight";
import { unitAt } from "./test-units";

const piece = (size: number, on: number | null): Terrain => ({
  footprint: [],
  size,
  kind: "platform",
  on,
  access_points: [],
  group: null,
});

const stack = [piece(1, 2), piece(3, null), piece(2, 1), piece(2, null)];

test("effective size sums the stack under a piece", () => {
  expect(effectiveSize(stack, 0)).toBe(6);
  expect(effectiveSize(stack, 1)).toBe(3);
});

test("the walk stops at the engine's stack depth, as at a cycle or a missing piece", () => {
  expect(effectiveSize([piece(1, 1), piece(1, 0)], 0)).toBe(terrain_stack_depth_max);
  expect(effectiveSize([piece(1, 7)], 0)).toBe(1);
});

test("draw order is lowest first, without removed terrain", () => {
  const order = terrainInDrawOrder(stack, [3]);
  expect(order.map((entry) => entry.index)).toEqual([1, 2, 0]);
});

test("only deployed, living Units with Models are on the board", () => {
  const units = [
    unitAt(1, [[0, 0]]),
    unitAt(2, [[0, 0]], { deployed: false }),
    unitAt(3, []),
    unitAt(4, [[0, 0]], { destroyed: true }),
  ];
  expect(deployedUnits(units).map((unit) => unit.id)).toEqual([1]);
});

test("no Mission Marker is shown before the Deployment Card places them", () => {
  const on = { on_battlefield: true };
  const markers = [on, { on_battlefield: false }];
  expect(markersShown({ deployment: null, markers } as unknown as GameView)).toEqual([]);
  expect(markersShown({ deployment: "x", markers } as unknown as GameView)).toEqual([on]);
});

const square = (from: number, to: number, size: number, on: number | null): Terrain => ({
  ...piece(size, on),
  footprint: [
    { x: from, y: from },
    { x: to, y: from },
    { x: to, y: to },
    { x: from, y: to },
  ],
});

test("the terrain under a point is the tallest piece there, with its Effective Size", () => {
  const terrain = [square(0, 400, 2, null), square(100, 200, 1, 0)];
  const at = (x: number, removed: number[] = []) => terrainAt(terrain, removed, { x, y: x });
  expect(at(150)).toEqual({ kind: "platform", size: 1, effective_size: 3 });
  expect(at(300)).toEqual({ kind: "platform", size: 2, effective_size: 2 });
  expect(at(150, [1])).toEqual({ kind: "platform", size: 2, effective_size: 2 });
  expect(terrainAt(terrain, [], { x: 500, y: 500 })).toBeNull();
});

test("a tooltip shows the Effective Size only where stacking changes it", () => {
  expect(terrainTooltipOf({ kind: "wall", size: 2, effective_size: 2 })).toEqual([
    "Wall",
    "Size 2",
  ]);
  expect(terrainTooltipOf({ kind: "platform", size: 1, effective_size: 3 })).toEqual([
    "Platform",
    "Size 1",
    "Effective Size 3",
  ]);
});
