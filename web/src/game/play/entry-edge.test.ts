import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { GameView, PlayerColour, Segment } from "../../gen/engine";
import { baseRadius, deployFrom, ownEntryStretches } from "./entry-edge";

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

describe("deployFrom", () => {
  // R-033, as `entryAlong` accepts it: the centre one radius outside the edge.
  it("puts the Base outside each side, touching it", () => {
    expect(deployFrom([top], 63, { x: 900, y: 337 })).toEqual({ x: 900, y: -63 });
    expect(deployFrom([bottom], 63, { x: 3100, y: 3000 })).toEqual({ x: 3100, y: 3663 });
    expect(deployFrom([left], 63, { x: 400, y: 1500 })).toEqual({ x: -63, y: 1500 });
    expect(deployFrom([right], 63, { x: 4000, y: 500 })).toEqual({ x: 4863, y: 500 });
  });

  it("keeps the centre within the stretch", () => {
    expect(deployFrom([top], 63, { x: 100, y: 300 })).toEqual({ x: 600, y: -63 });
    expect(deployFrom([top], 63, { x: 4000, y: 300 })).toEqual({ x: 1800, y: -63 });
  });

  it("takes the nearest stretch, and none from no stretch", () => {
    expect(deployFrom([top, right], 63, { x: 4500, y: 800 })).toEqual({ x: 4863, y: 800 });
    expect(deployFrom([], 63, { x: 0, y: 0 })).toBeNull();
  });
});

describe("baseRadius", () => {
  // The engine's `baseRadiusFromMillimetres`: half the diameter, rounding half up (R-041).
  it("turns a Base's diameter into 1/100 inch", () => {
    expect([25, 32, 40, 50].map(baseRadius)).toEqual([49, 63, 79, 98]);
  });
});
