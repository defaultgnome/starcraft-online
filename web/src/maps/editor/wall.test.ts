import { describe, expect, it } from "vitest";
import { wallCorners } from "./wall";

const field = { width: 5400, height: 3600 };

describe("wallCorners", () => {
  it("adds the parallel edge 0.25 inch to the right of the drawn one", () => {
    expect(wallCorners(field, { x: 1000, y: 1000 }, { x: 2000, y: 1000 })).toEqual([
      { x: 1000, y: 1000 },
      { x: 2000, y: 1000 },
      { x: 2000, y: 1025 },
      { x: 1000, y: 1025 },
    ]);
  });

  it("keeps the width on a slant", () => {
    // Along (3, 4): the offset is 25 * (-4/5, 3/5).
    expect(wallCorners(field, { x: 1000, y: 1000 }, { x: 1300, y: 1400 }).slice(2)).toEqual([
      { x: 1280, y: 1415 },
      { x: 980, y: 1015 },
    ]);
  });

  it("goes to the other side where the right side is off the battlefield", () => {
    expect(wallCorners(field, { x: 0, y: 3600 }, { x: 500, y: 3600 }).slice(2)).toEqual([
      { x: 500, y: 3575 },
      { x: 0, y: 3575 },
    ]);
  });
});
