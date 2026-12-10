import { describe, expect, it } from "vitest";
import type { Base } from "../../gen/engine";
import { baseHalfWidth, baseOfCircle, baseReach, spinesOf } from "./base-shape";
import { basePath } from "./draw-shapes";

// One pixel per world unit, no offset: screen points are world points.
const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const at = { x: 500, y: 400 };
const hydralisk: Base = { oval: { radius: 79, half_spine: 118 } };
const raven: Base = { cross: { radius: 4, half_spine: 193 } };

type Call = [string, ...number[]];

function trace(base: Base, facing: number, grow_px = 0, view = camera): Call[] {
  const calls: Call[] = [];
  const record =
    (name: string) =>
    (...args: number[]) =>
      calls.push([name, ...args]);
  const ctx = {
    beginPath: record("beginPath"),
    moveTo: record("moveTo"),
    arc: record("arc"),
    closePath: record("closePath"),
  } as unknown as CanvasRenderingContext2D;
  basePath(ctx, view, at, base, facing, grow_px);
  return calls;
}

const names = (calls: Call[]) => calls.map(([name]) => name);

describe("basePath", () => {
  it("draws a round Base as one full arc", () => {
    const calls = trace({ circle: { radius: 63 } }, 0);
    expect(names(calls)).toEqual(["beginPath", "arc"]);
    expect(calls[1]).toEqual(["arc", 500, 400, 63, 0, 2 * Math.PI]);
  });

  it("draws an oval as one capsule: two arcs at the spine's ends", () => {
    const calls = trace(hydralisk, 0);
    expect(names(calls)).toEqual(["beginPath", "moveTo", "arc", "arc", "closePath"]);
    const [far, near] = calls.filter(([name]) => name === "arc");
    // Facing 0 is +x: the far end is to the right, the near end to the left.
    expect(far?.slice(1, 4)).toEqual([618, 400, 79]);
    expect(near?.slice(1, 4)).toEqual([382, 400, 79]);
  });

  it("turns the oval a quarter at facing 16, towards +y", () => {
    const [, , far, near] = trace(hydralisk, 16);
    expect(far?.[1]).toBeCloseTo(500);
    expect(far?.[2]).toBeCloseTo(518);
    expect(near?.[1]).toBeCloseTo(500);
    expect(near?.[2]).toBeCloseTo(282);
  });

  it("draws a cross as two capsules in one path", () => {
    const calls = trace(raven, 0);
    expect(names(calls)).toEqual([
      "beginPath",
      "moveTo",
      "arc",
      "arc",
      "closePath",
      "moveTo",
      "arc",
      "arc",
      "closePath",
    ]);
    const arcs = calls.filter(([name]) => name === "arc");
    expect(arcs[0]?.slice(1, 4)).toEqual([693, 400, 4]);
    // The second arm is a quarter turn on.
    expect(arcs[2]?.[1]).toBeCloseTo(500);
    expect(arcs[2]?.[2]).toBeCloseTo(593);
  });

  it("keeps a thin cross visible: the arm is at least 3 px a side, and rings grow it", () => {
    // 4 world units are 2 px here, so the floor holds it at 3.
    const [, , far] = trace(raven, 0, 0, { scale: 0.5, offset_x: 0, offset_y: 0 });
    expect(far?.[3]).toBe(3);
    const [, , grown] = trace(raven, 0, 4, { scale: 0.5, offset_x: 0, offset_y: 0 });
    expect(grown?.[3]).toBe(7);
  });
});

describe("shapes", () => {
  it("gives a cross two spines at right angles and an oval one", () => {
    expect(spinesOf(raven, at, 0)).toHaveLength(2);
    expect(spinesOf(hydralisk, at, 0)).toHaveLength(1);
    expect(spinesOf({ circle: { radius: 50 } }, at, 9)).toEqual([{ a: at, b: at }]);
  });

  it("measures half the width and the reach", () => {
    expect(baseHalfWidth(hydralisk)).toBe(79);
    expect(baseReach({ circle: { radius: 63 } })).toBe(63);
    expect(baseReach(hydralisk)).toBe(197);
    expect(baseReach(raven)).toBe(197);
  });

  it("reads a token's Circle back as a Base", () => {
    const circle = { centre: at, radius: 79, half_spine: 118, facing: 0, cross: false };
    expect(baseOfCircle(circle)).toEqual(hydralisk);
    expect(baseOfCircle({ ...circle, radius: 4, half_spine: 193, cross: true })).toEqual(raven);
    expect(baseOfCircle({ ...circle, half_spine: 0 })).toEqual({ circle: { radius: 79 } });
  });
});
