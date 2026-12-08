import { describe, expect, it } from "vitest";
import type { Point } from "../schema";
import {
  boundingBox,
  centroid,
  clampToRect,
  containsPoint,
  hasPositiveWinding,
  isConvex,
  isSimple,
  normalizeFootprint,
  pointOnSegment,
  rotateDegrees,
  rotateQuarter,
  signedArea2,
  snapToGrid,
  translate,
} from "./geometry";
import { rect } from "./test-helpers";

const square = rect(0, 0, 10, 10);

describe("isConvex (engine parity)", () => {
  it("accepts a square and a triangle", () => {
    expect(isConvex(square)).toBe(true);
    expect(
      isConvex([
        { x: 0, y: 0 },
        { x: 10, y: 0 },
        { x: 0, y: 10 },
      ]),
    ).toBe(true);
  });

  it("rejects fewer than three vertices", () => {
    expect(isConvex(square.slice(0, 2))).toBe(false);
  });

  it("rejects a collinear vertex", () => {
    const points = [{ x: 0, y: 0 }, { x: 5, y: 0 }, ...square.slice(1)];
    expect(isConvex(points)).toBe(false);
  });

  it("rejects a bow tie", () => {
    const bow: Point[] = [
      { x: 0, y: 0 },
      { x: 10, y: 10 },
      { x: 10, y: 0 },
      { x: 0, y: 10 },
    ];
    expect(isConvex(bow)).toBe(false);
  });

  it("rejects a pentagram, whose turns all have one sign, by the x-flip rule", () => {
    const star: Point[] = [0, 2, 4, 1, 3].map((k) => ({
      x: Math.round(1000 * Math.sin((2 * Math.PI * k) / 5)),
      y: Math.round(-1000 * Math.cos((2 * Math.PI * k) / 5)),
    }));
    expect(isConvex(star)).toBe(false);
  });
});

describe("winding", () => {
  const seed = [
    rect(2400, 1500, 3000, 2100),
    rect(600, 600, 1800, 1500),
    rect(900, 700, 1500, 1100),
  ];

  it("accepts the seed footprints", () => {
    for (const footprint of seed) expect(hasPositiveWinding(footprint)).toBe(true);
  });

  it("rejects them reversed", () => {
    for (const footprint of seed) {
      const reversed = [...footprint].reverse();
      expect(isConvex(reversed)).toBe(true);
      expect(hasPositiveWinding(reversed)).toBe(false);
    }
  });

  it("gives positive area to the engine's winding", () => {
    expect(signedArea2(square)).toBe(200);
    expect(signedArea2([...square].reverse())).toBe(-200);
  });
});

describe("normalizeFootprint", () => {
  it("drops repeats and collinear vertices", () => {
    const messy = [
      { x: 0, y: 0 },
      { x: 0, y: 0 },
      { x: 5, y: 0 },
      ...square.slice(1),
      { x: 0, y: 0 },
    ];
    expect(normalizeFootprint(messy)).toEqual(square);
  });

  it("orients negative outlines positive", () => {
    const normalized = normalizeFootprint([...square].reverse()) ?? [];
    expect(hasPositiveWinding(normalized)).toBe(true);
    expect(normalized).toHaveLength(4);
  });

  it("returns null for degenerate outlines", () => {
    expect(
      normalizeFootprint([
        { x: 0, y: 0 },
        { x: 5, y: 5 },
      ]),
    ).toBeNull();
    expect(
      normalizeFootprint([
        { x: 0, y: 0 },
        { x: 5, y: 0 },
        { x: 10, y: 0 },
      ]),
    ).toBeNull();
  });
});

describe("isSimple", () => {
  it("is true for a square and false for a bow tie", () => {
    expect(isSimple(square)).toBe(true);
    const bow = [
      { x: 0, y: 0 },
      { x: 10, y: 10 },
      { x: 10, y: 0 },
      { x: 0, y: 10 },
    ];
    expect(isSimple(bow)).toBe(false);
  });

  it("is false when a vertex touches a far edge", () => {
    const touching = [
      { x: 0, y: 0 },
      { x: 10, y: 0 },
      { x: 10, y: 10 },
      { x: 5, y: 0 },
      { x: 0, y: 10 },
    ];
    expect(isSimple(touching)).toBe(false);
  });
});

describe("points and rounding", () => {
  it("finds points on segments, ends included", () => {
    const s = { a: { x: 0, y: 0 }, b: { x: 4, y: 4 } };
    expect(pointOnSegment({ x: 2, y: 2 }, s)).toBe(true);
    expect(pointOnSegment({ x: 4, y: 4 }, s)).toBe(true);
    expect(pointOnSegment({ x: 5, y: 5 }, s)).toBe(false);
    expect(pointOnSegment({ x: 2, y: 3 }, s)).toBe(false);
  });

  it("contains edge and inside points", () => {
    expect(containsPoint(square, { x: 0, y: 5 })).toBe(true);
    expect(containsPoint(square, { x: 5, y: 5 })).toBe(true);
    expect(containsPoint(square, { x: 11, y: 5 })).toBe(false);
  });

  it("snaps negatives and halfway values without negative zero", () => {
    expect(snapToGrid({ x: -2, y: 7 }, 5)).toEqual({ x: 0, y: 5 });
    expect(Object.is(snapToGrid({ x: -2, y: 7 }, 5).x, 0)).toBe(true);
    expect(snapToGrid({ x: 2.5, y: -2.5 }, 5)).toEqual({ x: 5, y: 0 });
    expect(Object.is(snapToGrid({ x: 2.5, y: -2.5 }, 5).y, 0)).toBe(true);
    expect(snapToGrid({ x: -7, y: -8 }, 5)).toEqual({ x: -5, y: -10 });
  });

  it("clamps and translates", () => {
    expect(clampToRect({ x: -5, y: 99 }, 50, 60)).toEqual({ x: 0, y: 60 });
    expect(translate([{ x: 1, y: 2 }], -1, -2)).toEqual([{ x: 0, y: 0 }]);
    expect(Object.is(translate([{ x: 1, y: 2 }], -1, -2)[0]?.x, 0)).toBe(true);
  });

  it("measures boxes and centres", () => {
    expect(boundingBox(square)).toEqual({ min: { x: 0, y: 0 }, max: { x: 10, y: 10 } });
    expect(centroid(square)).toEqual({ x: 5, y: 5 });
  });
});

describe("rotation", () => {
  const center = { x: 5, y: 5 };
  const wedge: Point[] = [
    { x: 0, y: 0 },
    { x: 10, y: 0 },
    { x: 10, y: 4 },
  ];

  it("turns clockwise on screen: right of centre goes below it", () => {
    expect(rotateQuarter([{ x: 10, y: 5 }], center, 1)).toEqual([{ x: 5, y: 10 }]);
  });

  it("four quarters are the identity and keep the winding", () => {
    expect(rotateQuarter(wedge, center, 4)).toEqual(wedge);
    expect(rotateQuarter(wedge, center, -1)).toEqual(rotateQuarter(wedge, center, 3));
    expect(hasPositiveWinding(rotateQuarter(wedge, center, 1))).toBe(true);
  });

  it("rotates by degrees to whole numbers", () => {
    const turned = rotateDegrees(square, center, 90);
    expect(turned).toEqual(rotateQuarter(square, center, 1));
    expect(rotateDegrees(square, center, 45).every((p) => Number.isInteger(p.x))).toBe(true);
  });

  it("can break a thin piece: rounding makes a vertex straight or reflex", () => {
    const thin: Point[] = [
      { x: 0, y: 0 },
      { x: 32, y: -1 },
      { x: 64, y: 0 },
      { x: 32, y: 5 },
    ];
    expect(hasPositiveWinding(thin)).toBe(true);
    expect(hasPositiveWinding(rotateDegrees(thin, { x: 3, y: 5 }, 46))).toBe(false);
  });
});
