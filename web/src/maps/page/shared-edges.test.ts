import { describe, expect, it } from "vitest";
import { edgeRuns } from "./shared-edges";

const edge = { a: { x: 0, y: 0 }, b: { x: 1000, y: 0 } };

describe("edgeRuns", () => {
  it("is one solid run with no neighbours", () => {
    expect(edgeRuns(edge, [])).toEqual([{ from: 0, to: 1, shared: false }]);
  });

  it("marks an identical shared edge entirely shared", () => {
    const twin = { a: { x: 1000, y: 0 }, b: { x: 0, y: 0 } };
    expect(edgeRuns(edge, [twin])).toEqual([{ from: 0, to: 1, shared: true }]);
  });

  it("marks only the overlap at a T-junction", () => {
    const short = { a: { x: 250, y: 0 }, b: { x: 750, y: 0 } };
    expect(edgeRuns(edge, [short])).toEqual([
      { from: 0, to: 0.25, shared: false },
      { from: 0.25, to: 0.75, shared: true },
      { from: 0.75, to: 1, shared: false },
    ]);
  });

  it("ignores parallel but separate and merely touching edges", () => {
    const apart = { a: { x: 0, y: 5 }, b: { x: 1000, y: 5 } };
    const touching = { a: { x: 1000, y: 0 }, b: { x: 1000, y: 500 } };
    expect(edgeRuns(edge, [apart, touching])).toEqual([{ from: 0, to: 1, shared: false }]);
  });

  it("merges overlapping neighbours", () => {
    const left = { a: { x: 0, y: 0 }, b: { x: 600, y: 0 } };
    const right = { a: { x: 400, y: 0 }, b: { x: 1000, y: 0 } };
    expect(edgeRuns(edge, [left, right])).toEqual([{ from: 0, to: 1, shared: true }]);
  });
});
