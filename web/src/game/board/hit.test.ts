import { expect, test } from "vitest";
import type { Base, Unit } from "../../gen/engine";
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

const shaped = (base: Base, facing: number) => {
  const unit = unitAt(7, [[2000, 2000]]);
  return [{ ...unit, models: [{ ...unit.models[0], base, facing }] } as Unit];
};

test("a thin Raven arm is hit along its length, not only at the centre", () => {
  const raven = shaped({ cross: { radius: 4, half_spine: 193 } }, 0);
  // The tip of the arm along +x, and a point on the arm along +y.
  expect(modelAt(raven, { x: 2190, y: 2000 }, 0)).toEqual({ unit: 7, model: 0 });
  expect(modelAt(raven, { x: 2000, y: 2190 }, 0)).toEqual({ unit: 7, model: 0 });
  // A few units beside the 8 mm arm still hits (the minimum hit width), a notch far off does not.
  expect(modelAt(raven, { x: 2100, y: 2025 }, 0)).toEqual({ unit: 7, model: 0 });
  expect(modelAt(raven, { x: 2150, y: 2150 }, 0)).toBeNull();
});

test("a Raven arm's widened hit area does not steal a tap from the round Model beside it", () => {
  const raven = shaped({ cross: { radius: 4, half_spine: 193 } }, 0);
  const beside = unitAt(8, [[2215, 2000]]);
  const units = [...raven, beside];
  // 25 from the arm tip (a hit by the minimum width) but 10 inside the round base of Unit 8.
  const tap = { x: 2205, y: 2000 };
  expect(modelAt(units, tap, 0)).toEqual({ unit: 8, model: 0 });
  // Drawn the other way round, the round Model still wins.
  expect(modelAt([beside, ...raven], tap, 0)).toEqual({ unit: 8, model: 0 });
});

test("an oval is hit where it lies: lengthwise at its facing, not in the corners", () => {
  const hydralisk = (facing: number) => shaped({ oval: { radius: 79, half_spine: 118 } }, facing);
  const tip = { x: 2190, y: 2000 };
  expect(modelAt(hydralisk(0), tip, 0)).toEqual({ unit: 7, model: 0 });
  expect(modelAt(hydralisk(16), tip, 0)).toBeNull();
  expect(modelAt(hydralisk(16), { x: 2000, y: 2190 }, 0)).toEqual({ unit: 7, model: 0 });
  // A corner of the box round the oval is off it.
  expect(modelAt(hydralisk(0), { x: 2150, y: 2075 }, 0)).toBeNull();
});

test("empty board and Units off the board hit nothing", () => {
  expect(modelAt(units, { x: 2000, y: 2000 }, 0)).toBeNull();
  expect(modelAt(units, { x: 900, y: 900 }, 0)).toBeNull();
  expect(modelAt(units, { x: 700, y: 700 }, 0)).toBeNull();
});
