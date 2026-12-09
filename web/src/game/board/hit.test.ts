import { expect, test } from "vitest";
import { modelAt } from "./hit";
import { unitAt } from "./test-units";

const units = [
  unitAt(1, [
    [100, 100],
    [300, 100],
  ]),
  unitAt(2, [[320, 100]]),
  unitAt(3, [[900, 900]], { deployed: false }),
  unitAt(4, [[700, 700]], { destroyed: true }),
];

test("a point in or on a base hits that Model", () => {
  expect(modelAt(units, { x: 100, y: 100 }, 0)).toEqual({ unit: 1, model: 0 });
  expect(modelAt(units, { x: 150, y: 100 }, 0)).toEqual({ unit: 1, model: 0 });
});

test("slop widens the base", () => {
  expect(modelAt(units, { x: 160, y: 100 }, 0)).toBeNull();
  expect(modelAt(units, { x: 160, y: 100 }, 10)).toEqual({ unit: 1, model: 0 });
});

test("an overlap goes to the Unit drawn later", () => {
  expect(modelAt(units, { x: 310, y: 100 }, 0)).toEqual({ unit: 2, model: 0 });
});

test("empty board and Units off the board hit nothing", () => {
  expect(modelAt(units, { x: 2000, y: 2000 }, 0)).toBeNull();
  expect(modelAt(units, { x: 900, y: 900 }, 0)).toBeNull();
  expect(modelAt(units, { x: 700, y: 700 }, 0)).toBeNull();
});
