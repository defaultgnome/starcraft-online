import { describe, expect, it } from "vitest";
import type { Point } from "../schema";
import {
  accessPointEdge,
  constrainAccessPoint,
  edgeLattice,
  reprojectAccessPoints,
} from "./access";
import { pointOnSegment, rotateDegrees, rotateQuarter } from "./geometry";
import { at } from "./assert";
import { rect } from "./test-helpers";

const platform = rect(600, 600, 1800, 1500);

describe("accessPointEdge", () => {
  it("finds the edge holding both ends", () => {
    const left = { a: { x: 600, y: 900 }, b: { x: 600, y: 1200 } };
    expect(accessPointEdge(platform, left)).toBe(3);
    const top = { a: { x: 700, y: 600 }, b: { x: 900, y: 600 } };
    expect(accessPointEdge(platform, top)).toBe(0);
  });

  it("refuses equal ends, off-edge ends and ends on different edges", () => {
    const p = { x: 600, y: 900 };
    expect(accessPointEdge(platform, { a: p, b: p })).toBeNull();
    expect(accessPointEdge(platform, { a: p, b: { x: 700, y: 900 } })).toBeNull();
    expect(accessPointEdge(platform, { a: { x: 600, y: 900 }, b: { x: 900, y: 600 } })).toBeNull();
  });
});

describe("edgeLattice", () => {
  it("steps by one along an axis edge", () => {
    expect(edgeLattice({ x: 0, y: 0 }, { x: 0, y: 5 })).toEqual({ step: { x: 0, y: 1 }, count: 6 });
  });

  it("has only the end points on a gcd-1 edge", () => {
    expect(edgeLattice({ x: 0, y: 0 }, { x: 3, y: 5 })).toEqual({ step: { x: 3, y: 5 }, count: 2 });
  });
});

describe("constrainAccessPoint", () => {
  it("snaps to the grid along an axis edge", () => {
    const access = constrainAccessPoint(platform, 3, { x: 590, y: 1190 }, { x: 640, y: 910 }, 100);
    expect(access).toEqual({ a: { x: 600, y: 1200 }, b: { x: 600, y: 900 } });
  });

  it("widens equal ends to two points", () => {
    const access = constrainAccessPoint(platform, 0, { x: 900, y: 0 }, { x: 905, y: 700 }, 100);
    expect(access).not.toBeNull();
    expect(access?.a).not.toEqual(access?.b);
    expect(access && accessPointEdge(platform, access)).toBe(0);
  });

  it("uses only the end points on a gcd-1 edge", () => {
    const slope: Point[] = [
      { x: 0, y: 0 },
      { x: 3, y: 5 },
      { x: 0, y: 8 },
    ];
    const access = constrainAccessPoint(slope, 0, { x: 1, y: 1 }, { x: 2, y: 4 }, 10);
    expect(access).toEqual({ a: { x: 0, y: 0 }, b: { x: 3, y: 5 } });
  });

  it("returns null for an edge out of range", () => {
    expect(constrainAccessPoint(platform, 4, { x: 0, y: 0 }, { x: 1, y: 1 }, 1)).toBeNull();
    expect(constrainAccessPoint(platform, -1, { x: 0, y: 0 }, { x: 1, y: 1 }, 1)).toBeNull();
  });
});

describe("reprojectAccessPoints", () => {
  const access = [{ a: { x: 600, y: 900 }, b: { x: 600, y: 1200 } }];

  it("keeps access points on their edge after a quarter rotation", () => {
    const after = rotateQuarter(platform, { x: 1200, y: 1050 }, 1);
    const moved = reprojectAccessPoints(platform, after, access);
    expect(moved).toHaveLength(1);
    expect(accessPointEdge(after, moved[0] ?? at(access, 0))).toBe(3);
  });

  it("keeps access points on their edge after a free rotation", () => {
    const after = rotateDegrees(platform, { x: 1200, y: 1050 }, 33);
    const moved = reprojectAccessPoints(platform, after, access);
    const edge = accessPointEdge(after, at(moved, 0));
    expect(edge).toBe(3);
    const side = { a: at(after, 3), b: at(after, 0) };
    expect(pointOnSegment(at(moved, 0).a, side)).toBe(true);
    expect(pointOnSegment(at(moved, 0).b, side)).toBe(true);
  });

  it("keeps an off-edge access point as it is", () => {
    const stray = [{ a: { x: 5, y: 5 }, b: { x: 7, y: 7 } }];
    expect(reprojectAccessPoints(platform, platform, stray)).toEqual(stray);
  });
});
