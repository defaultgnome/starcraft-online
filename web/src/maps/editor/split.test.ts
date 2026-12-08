import { describe, expect, it } from "vitest";
import { footprint_vertex_count_max } from "../limits";
import type { Point } from "../schema";
import { hasPositiveWinding, normalizeFootprint, signedArea2 } from "./geometry";
import { splitConvex } from "./split";

function points(pairs: number[][]): Point[] {
  return pairs.map(([x, y]) => ({ x: x ?? 0, y: y ?? 0 }));
}

const L = points([
  [0, 0],
  [20, 0],
  [20, 10],
  [10, 10],
  [10, 30],
  [0, 30],
]);
const U = points([
  [0, 0],
  [10, 0],
  [10, 20],
  [20, 20],
  [20, 0],
  [30, 0],
  [30, 30],
  [0, 30],
]);
const comb = points([
  [0, 0],
  [10, 0],
  [10, 20],
  [20, 20],
  [20, 0],
  [30, 0],
  [30, 20],
  [40, 20],
  [40, 0],
  [50, 0],
  [50, 30],
  [0, 30],
]);

function expectValidSplit(outline: Point[], parts: Point[][] | null): Point[][] {
  expect(parts).not.toBeNull();
  const result = parts ?? [];
  const whole = normalizeFootprint(outline) ?? [];
  let area2 = 0;
  for (const part of result) {
    expect(hasPositiveWinding(part)).toBe(true);
    expect(part.length).toBeLessThanOrEqual(footprint_vertex_count_max);
    for (const vertex of part) {
      expect(whole.some((p) => p.x === vertex.x && p.y === vertex.y)).toBe(true);
    }
    area2 += signedArea2(part);
  }
  expect(area2).toBe(signedArea2(whole));
  return result;
}

describe("splitConvex", () => {
  it("returns a convex outline whole", () => {
    const square = points([
      [0, 0],
      [10, 0],
      [10, 10],
      [0, 10],
    ]);
    expect(splitConvex(square)).toEqual([square]);
  });

  it("splits an L into two", () => {
    expect(expectValidSplit(L, splitConvex(L))).toHaveLength(2);
  });

  it("splits a U into three", () => {
    expect(expectValidSplit(U, splitConvex(U))).toHaveLength(3);
  });

  it("splits a comb into several", () => {
    const parts = expectValidSplit(comb, splitConvex(comb));
    expect(parts.length).toBeGreaterThan(3);
  });

  it("accepts either winding", () => {
    expectValidSplit(L, splitConvex([...L].reverse()));
  });

  it("orders parts by their lowest, then leftmost vertex", () => {
    const parts = splitConvex(U) ?? [];
    const lowest = parts.map((part) =>
      part.reduce((best, p) => (p.y < best.y || (p.y === best.y && p.x < best.x) ? p : best)),
    );
    const sorted = [...lowest].sort((a, b) => a.y - b.y || a.x - b.x);
    expect(lowest).toEqual(sorted);
  });

  it("refuses a self-intersecting outline", () => {
    const bow = points([
      [0, 0],
      [10, 10],
      [10, 0],
      [0, 10],
    ]);
    expect(splitConvex(bow)).toBeNull();
  });

  it("refuses a degenerate outline", () => {
    expect(
      splitConvex(
        points([
          [0, 0],
          [5, 0],
          [10, 0],
        ]),
      ),
    ).toBeNull();
  });

  it("splits a convex outline with too many vertices", () => {
    const circle = Array.from({ length: 24 }, (_, k) => ({
      x: Math.round(5000 + 4000 * Math.sin((2 * Math.PI * k) / 24)),
      y: Math.round(5000 - 4000 * Math.cos((2 * Math.PI * k) / 24)),
    }));
    expectValidSplit(circle, splitConvex(circle));
    expect((splitConvex(circle) ?? []).length).toBeGreaterThan(1);
  });
});
