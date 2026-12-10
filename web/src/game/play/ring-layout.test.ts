import { describe, expect, it } from "vitest";
import { cardSpot, dockLayout, petal_px, petalsOf, ringLayout } from "./ring-layout";

const size = { width: 1000, height: 800 };
const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const at = (x: number, y: number, radius = 10) => [{ position: { x, y }, radius }];
const entry = (label: string) => ({ label, selected: false, choose: () => {} });

describe("ringLayout", () => {
  it("puts the first petal at 12 o'clock and the rest clockwise", () => {
    const ring = ringLayout(at(500, 400), camera, size, 4);
    const [top, right, bottom, left] = ring?.petals ?? [];
    expect(top?.x).toBeCloseTo(500);
    expect(top?.y).toBeLessThan(400);
    expect(right?.x).toBeGreaterThan(500);
    expect(bottom?.y).toBeGreaterThan(400);
    expect(left?.x).toBeLessThan(500);
  });

  it("keeps 56 px for a small Unit", () => {
    const ring = ringLayout(at(500, 400), camera, size, 3);
    expect(400 - (ring?.petals[0]?.y ?? 0)).toBeCloseTo(56);
  });

  it("grows the radius with the Unit's on-screen extent", () => {
    const big = ringLayout(at(500, 400, 100), camera, size, 3);
    expect(400 - (big?.petals[0]?.y ?? 0)).toBeCloseTo(128);
  });

  it("spreads many petals so they do not overlap", () => {
    const { petals } = ringLayout(at(500, 400), camera, size, 9) ?? { petals: [] };
    const [a, b] = petals;
    const gap = Math.hypot((a?.x ?? 0) - (b?.x ?? 0), (a?.y ?? 0) - (b?.y ?? 0));
    expect(gap).toBeGreaterThanOrEqual(petal_px);
  });

  it("shifts the whole ring inside the board near an edge", () => {
    const middle = ringLayout(at(500, 400), camera, size, 4);
    const edge = ringLayout(at(5, 5), camera, size, 4);
    for (const petal of edge?.petals ?? []) {
      expect(petal.x).toBeGreaterThanOrEqual(petal_px / 2);
      expect(petal.y).toBeGreaterThanOrEqual(petal_px / 2);
    }
    // The shape is kept: the first two petals stay the same distance apart.
    const [a, b] = middle?.petals ?? [];
    const [c, d] = edge?.petals ?? [];
    expect((b?.x ?? 0) - (a?.x ?? 0)).toBeCloseTo((d?.x ?? 0) - (c?.x ?? 0));
  });

  it("shows no ring for a Unit panned off the board", () => {
    expect(ringLayout(at(-50, 400), camera, size, 3)).toBeNull();
    expect(ringLayout(at(500, 900), camera, size, 3)).toBeNull();
  });
});

describe("dockLayout", () => {
  it("lays the dock in a row above the bottom edge", () => {
    const { petals } = dockLayout(size, 3);
    expect(new Set(petals.map((petal) => petal.y)).size).toBe(1);
    expect(petals[0]?.y).toBeLessThan(size.height - petal_px);
    expect((petals[0]?.x ?? 0) + (petals[2]?.x ?? 0)).toBeCloseTo(size.width);
  });
});

describe("cardSpot", () => {
  it("puts the card below the ring, above when there is no room", () => {
    const high = ringLayout(at(500, 200), camera, size, 3);
    expect(cardSpot(high?.box ?? dockLayout(size, 1).box, size).side).toBe("below");
    expect(cardSpot(dockLayout(size, 3).box, size).side).toBe("above");
  });
});

describe("petalsOf", () => {
  const base = { actions: ["move", "hold", "close_ranks"] as const, ending: true, info: true };

  it("lists built Actions, then End activation, then info", () => {
    const petals = petalsOf({ ...base, actions: [...base.actions], acting: true, picking: null });
    expect(petals.map((petal) => petal.kind)).toEqual(["action", "action", "pass", "info"]);
  });

  it("lists info only when no Action is asked of you", () => {
    const petals = petalsOf({ ...base, actions: [...base.actions], acting: false, picking: null });
    expect(petals.map((petal) => petal.kind)).toEqual(["info"]);
  });

  it("lists the abilities alone while one is picked", () => {
    const picking = [entry("Stim"), entry("Cloak")];
    const petals = petalsOf({ ...base, actions: [...base.actions], acting: true, picking });
    expect(petals.map((petal) => petal.kind)).toEqual(["entry", "entry"]);
  });
});
