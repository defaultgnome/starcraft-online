import { describe, expect, it } from "vitest";
import type { FreeEdge } from "../../gen/engine";
import { nearestEdge } from "./ability-aim";

const left: FreeEdge = {
  edge: { side: "left", from: 0, to: 1000 },
  line: { a: { x: 0, y: 0 }, b: { x: 0, y: 1000 } },
};
// The middle stretch of the top edge: its ends, not its whole line, are what is near.
const top: FreeEdge = {
  edge: { side: "top", from: 800, to: 1000 },
  line: { a: { x: 800, y: 0 }, b: { x: 1000, y: 0 } },
};

describe("the table edge a tap names", () => {
  it("is the stretch nearest the tap", () => {
    expect(nearestEdge([left, top], { x: 100, y: 500 })).toBe(left);
    expect(nearestEdge([left, top], { x: 900, y: 500 })).toBe(top);
    expect(nearestEdge([left, top], { x: 200, y: 0 })).toBe(left);
  });

  it("is none where no stretch is free", () => {
    expect(nearestEdge([], { x: 1, y: 1 })).toBeNull();
  });
});
