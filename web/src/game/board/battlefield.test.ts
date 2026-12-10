import { expect, test } from "vitest";
import type { GameView, Terrain } from "../../gen/engine";
import {
  baseReach,
  deployedUnits,
  effectiveSize,
  markersShown,
  terrainInDrawOrder,
} from "./battlefield";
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

test("a stacking cycle is a bug", () => {
  expect(() => effectiveSize([piece(1, 1), piece(1, 0)], 0)).toThrow();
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

test("baseReach is the radius, or the radius and half spine of an oval or cross", () => {
  expect(baseReach({ circle: { radius: 63 } })).toBe(63);
  expect(baseReach({ oval: { radius: 79, half_spine: 118 } })).toBe(197);
  expect(baseReach({ cross: { radius: 39, half_spine: 158 } })).toBe(197);
});
