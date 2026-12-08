import { expect, test } from "vitest";
import type { Terrain } from "../../gen/engine";
import { deployedUnits, effectiveSize, terrainInDrawOrder } from "./battlefield";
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
