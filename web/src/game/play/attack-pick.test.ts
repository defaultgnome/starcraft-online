import { describe, expect, it } from "vitest";
import type { Model } from "../../gen/engine";
import { slid } from "./attack-pick";

const model = (radius: number): Model =>
  ({ position: { x: 1000, y: 1000 }, base: { circle: { radius } }, damage: 0 }) as Model;
const apart = (point: { x: number; y: number }) => (point.x - 1000) ** 2 + (point.y - 1000) ** 2;

describe("slid", () => {
  it("keeps a point on the edge of the legal region", () => {
    expect(slid(model(50), 250, { x: 1200, y: 1000 })).toEqual({ x: 1200, y: 1000 });
  });

  it("keeps a point inside the slack", () => {
    expect(slid(model(50), 250, { x: 1050, y: 900 })).toEqual({ x: 1050, y: 900 });
  });

  it("pulls a point beyond the slack back to it", () => {
    expect(slid(model(50), 250, { x: 1500, y: 1000 })).toEqual({ x: 1200, y: 1000 });
  });

  it("has no play when the template and the base are the same size", () => {
    expect(slid(model(250), 250, { x: 1100, y: 1100 })).toEqual({ x: 1000, y: 1000 });
  });

  it("slides within a base wider than the template", () => {
    expect(slid(model(295), 250, { x: 2000, y: 1000 })).toEqual({ x: 1045, y: 1000 });
  });

  it("never rounds a diagonal out of the region", () => {
    for (const to of [
      { x: 1500, y: 1500 },
      { x: 700, y: 1333 },
      { x: 1111, y: 123 },
    ]) {
      expect(apart(slid(model(63), 250, to))).toBeLessThanOrEqual(187 ** 2);
    }
  });
});
