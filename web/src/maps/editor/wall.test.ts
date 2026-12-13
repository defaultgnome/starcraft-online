import { describe, expect, it } from "vitest";
import { addWall, moveVertex } from "./ops";
import { emptyState, piece_props_default } from "./state";
import { accessPointEdge } from "./access";
import { at } from "./assert";
import { piece, rect, stateWith } from "./test-helpers";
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

describe("a slanted wall sticking out at both ends", () => {
  it.each([
    [
      { x: 0, y: 0 },
      { x: 1000, y: 1000 },
    ],
    [
      { x: 1000, y: 0 },
      { x: 1500, y: 3600 },
    ],
    [
      { x: 0, y: 1000 },
      { x: 5400, y: 1500 },
    ],
    [
      { x: 0, y: 0 },
      { x: 5400, y: 3600 },
    ],
  ])("is trimmed at the edges, keeping its width, from %o to %o", (from, to) => {
    const result = addWall(emptyState("Test", 5400, 3600), from, to, piece_props_default);
    if (!result.ok) throw new Error(result.reason);
    expect(result.state.pieces).toHaveLength(1);
    const length = Math.hypot(to.x - from.x, to.y - from.y);
    const off_line = at(result.state.pieces, 0).footprint.map(
      (p) => Math.abs((to.x - from.x) * (p.y - from.y) - (to.y - from.y) * (p.x - from.x)) / length,
    );
    expect(Math.max(...off_line)).toBeGreaterThan(24);
    expect(Math.max(...off_line)).toBeLessThan(26);
  });
});

describe("dragging a wall's corner", () => {
  const wall = stateWith([piece(0, rect(1000, 1000, 2000, 1025), { kind: "wall" })]);
  const dragged = (index: number, x: number, y: number) => {
    const result = moveVertex(wall, 0, index, { x, y });
    if (!result.ok) throw new Error(result.reason);
    return at(result.state.pieces, 0).footprint;
  };

  it("moves that end and keeps the width", () => {
    expect(dragged(1, 1000, 2000)).toEqual([
      { x: 1000, y: 1000 },
      { x: 1000, y: 2000 },
      { x: 975, y: 2000 },
      { x: 975, y: 1000 },
    ]);
  });

  it("works from the generated edge too", () => {
    expect(dragged(2, 3000, 1025)).toEqual([
      { x: 3000, y: 1025 },
      { x: 1000, y: 1025 },
      { x: 1000, y: 1000 },
      { x: 3000, y: 1000 },
    ]);
  });

  it("refuses a wall with no length", () => {
    expect(moveVertex(wall, 0, 1, { x: 1000, y: 1000 }).ok).toBe(false);
  });

  it("leaves a thicker piece to the free corner drag", () => {
    const block = stateWith([piece(0, rect(1000, 1000, 2000, 1100), { kind: "wall" })]);
    const result = moveVertex(block, 0, 1, { x: 2200, y: 900 });
    expect(result.ok && at(result.state.pieces, 0).footprint[1]).toEqual({ x: 2200, y: 900 });
  });
});

describe("dragging a wall's corner, regenerated corners", () => {
  it("does not throw when the regenerated wall is trimmed to a different corner count", () => {
    const added = addWall(
      emptyState("Test", 5400, 3600),
      { x: 0, y: 0 },
      { x: 1000, y: 1000 },
      piece_props_default,
    );
    if (!added.ok) throw new Error(added.reason);
    const index = at(added.state.pieces, 0).footprint.findIndex((p) => p.x === 982 && p.y === 1018);
    expect(index).toBeGreaterThanOrEqual(0);
    expect(() => moveVertex(added.state, 0, index, { x: 0, y: 0 })).not.toThrow();
  });

  it("keeps an access point on its face when the corners renumber", () => {
    const access_points = [{ a: { x: 1200, y: 1000 }, b: { x: 1400, y: 1000 } }];
    const wall = stateWith([
      piece(0, rect(1000, 1000, 2000, 1025), { kind: "wall", access_points }),
    ]);
    const result = moveVertex(wall, 0, 2, { x: 2200, y: 1025 });
    if (!result.ok) throw new Error(result.reason);
    const moved = at(at(result.state.pieces, 0).access_points, 0);
    expect([moved.a.y, moved.b.y]).toEqual([1000, 1000]);
  });

  it("never throws and keeps every access point on an edge, over many random drags", () => {
    // Fixed-seed linear congruential generator, so a failure replays.
    let seed = 7;
    const random = (below: number) => {
      seed = (seed * 1103515245 + 12345) % 2147483648;
      return seed % below;
    };
    const point = () => ({ x: random(5401), y: random(3601) });
    for (let round = 0; round < 2000; round += 1) {
      const added = addWall(emptyState("Test", 5400, 3600), point(), point(), piece_props_default);
      if (!added.ok) continue;
      const footprint = at(added.state.pieces, 0).footprint;
      const edge = random(footprint.length);
      const [a, b] = [at(footprint, edge), at(footprint, (edge + 1) % footprint.length)];
      const access_points = [{ a, b }];
      const state = { ...added.state, pieces: [{ ...at(added.state.pieces, 0), access_points }] };
      const result = moveVertex(state, 0, random(footprint.length), point());
      if (!result.ok) continue;
      const after = at(result.state.pieces, 0);
      for (const access of after.access_points) {
        expect(accessPointEdge(after.footprint, access)).not.toBeNull();
      }
    }
  });
});
