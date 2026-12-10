import { describe, expect, it } from "vitest";
import type { UnitProfile } from "../../gen/data";
import { baseReach } from "../board/base-shape";
import { baseOfProfile, baseRadius } from "./reserve-base";

describe("baseOfProfile", () => {
  const profile = (base_diameter_mm: number, base_shape: UnitProfile["base_shape"]) =>
    ({ base_diameter_mm, base_shape }) as UnitProfile;

  it("builds the engine's Bases: a capsule's reach is its length's radius", () => {
    expect(baseOfProfile(profile(32, { round: {} }))).toEqual({ circle: { radius: 63 } });
    expect(baseOfProfile(profile(100, { oval: { width_mm: 40 } }))).toEqual({
      oval: { radius: 79, half_spine: 118 },
    });
    expect(baseOfProfile(profile(100, { cross: { arm_width_mm: 2 } }))).toEqual({
      cross: { radius: 4, half_spine: 193 },
    });
  });

  it("reaches a Hydralisk's full half length", () => {
    expect(baseReach(baseOfProfile(profile(100, { oval: { width_mm: 40 } })))).toBe(197);
  });
});

describe("baseRadius", () => {
  // The engine's `baseRadiusFromMillimetres`: half the diameter, rounding half up (R-041).
  it("turns a Base's diameter into 1/100 inch", () => {
    expect([25, 32, 40, 50].map(baseRadius)).toEqual([49, 63, 79, 98]);
  });
});
