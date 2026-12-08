import { expect, test } from "vitest";
import { inchLabel, rulerLength } from "./ruler";

const origin = { x: 0, y: 0 };

test("length is the integer floor of the straight line", () => {
  expect(rulerLength(origin, { x: 300, y: 400 })).toBe(500);
  expect(rulerLength({ x: 100, y: 7 }, { x: 40, y: 7 })).toBe(60);
  expect(rulerLength(origin, origin)).toBe(0);
  // Just past a square and just short of the next one.
  expect(rulerLength(origin, { x: 99999, y: 447 })).toBe(99999);
  expect(rulerLength(origin, { x: 1, y: 1 })).toBe(1);
});

test("the label is inches with two digits", () => {
  expect(inchLabel(347)).toBe('3.47"');
  expect(inchLabel(5)).toBe('0.05"');
  expect(inchLabel(1200)).toBe('12.00"');
});
