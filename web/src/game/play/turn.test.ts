import { describe, expect, it } from "vitest";
import { turnable, turned } from "./turn";

describe("turned", () => {
  it("wraps both ways", () => {
    expect(turned(0, 1)).toBe(1);
    expect(turned(63, 1)).toBe(0);
    expect(turned(0, -1)).toBe(63);
    expect(turned(5, -8)).toBe(61);
    expect(turned(10, 64)).toBe(10);
  });
});

describe("turnable", () => {
  it("is false for a round Base only", () => {
    expect(turnable({ circle: { radius: 40 } })).toBe(false);
    expect(turnable({ oval: { radius: 79, half_spine: 118 } })).toBe(true);
    expect(turnable({ cross: { radius: 4, half_spine: 193 } })).toBe(true);
  });
});
