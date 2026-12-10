import { describe, expect, it } from "vitest";
import type { ContentData, UnitProfile } from "../../gen/data";
import type { GameView, PlayerColour, Segment } from "../../gen/engine";
import { baseReach } from "../board/base-shape";
import { baseOfProfile, baseRadius, ownEntryStretches, startLines } from "./entry-edge";

const edge = (colour: PlayerColour, side: string, from_inches: number, to_inches: number) => ({
  colour,
  side,
  from_inches,
  to_inches,
});
const content = {
  deployment_cards: [
    {
      id: "acropolis",
      entry_edges: [
        edge("red", "top", 6, 18),
        edge("red", "right", 3, 9),
        edge("blue", "bottom", 30, 42),
        edge("blue", "left", 12, 20),
      ],
    },
  ],
} as unknown as ContentData;
const viewOf = (colour: PlayerColour | null, deployment: string | null = "acropolis") =>
  ({
    deployment,
    map: { width: 4800, height: 3600 },
    players: [{ colour }, { colour: "blue" }],
  }) as unknown as GameView;

const top: Segment = { a: { x: 600, y: 0 }, b: { x: 1800, y: 0 } };
const right: Segment = { a: { x: 4800, y: 300 }, b: { x: 4800, y: 900 } };
const bottom: Segment = { a: { x: 3000, y: 3600 }, b: { x: 4200, y: 3600 } };
const left: Segment = { a: { x: 0, y: 1200 }, b: { x: 0, y: 2000 } };

describe("ownEntryStretches", () => {
  it("lays the seat's Colour's edges along their sides, in 1/100 inch", () => {
    expect(ownEntryStretches(viewOf("red"), content, 0)).toEqual([top, right]);
    expect(ownEntryStretches(viewOf("red"), content, 1)).toEqual([bottom, left]);
  });

  it("has none without a Colour or a Deployment Card", () => {
    expect(ownEntryStretches(viewOf(null), content, 0)).toEqual([]);
    expect(ownEntryStretches(viewOf("red", null), content, 0)).toEqual([]);
  });
});

describe("startLines", () => {
  it("moves each stretch out by the Base's radius, off the battlefield", () => {
    expect(startLines([top, right, bottom, left], 63)).toEqual([
      { a: { x: 600, y: -63 }, b: { x: 1800, y: -63 } },
      { a: { x: 4863, y: 300 }, b: { x: 4863, y: 900 } },
      { a: { x: 3000, y: 3663 }, b: { x: 4200, y: 3663 } },
      { a: { x: -63, y: 1200 }, b: { x: -63, y: 2000 } },
    ]);
  });
});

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

  it("starts a Hydralisk's Deploy a full length off the table", () => {
    const base = baseOfProfile(profile(100, { oval: { width_mm: 40 } }));
    expect(startLines([top], baseReach(base))).toEqual([
      { a: { x: 600, y: -197 }, b: { x: 1800, y: -197 } },
    ]);
  });
});

describe("baseRadius", () => {
  // The engine's `baseRadiusFromMillimetres`: half the diameter, rounding half up (R-041).
  it("turns a Base's diameter into 1/100 inch", () => {
    expect([25, 32, 40, 50].map(baseRadius)).toEqual([49, 63, 79, 98]);
  });
});
