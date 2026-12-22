import { describe, expect, it } from "vitest";
import { radiusPx } from "../board/draw-shapes";
import { ring_gap_px } from "../board/draw-units";
import { tap_slop_world } from "../board/hit";
import {
  badgeSpot,
  cardSpot,
  deployAnchor,
  dock_bottom_px,
  dockLayout,
  petal_px,
  petalsOf,
  pill_clear_px,
  shownAt,
  ringLayout,
  ringedModels,
} from "./ring-layout";

const size = { width: 1000, height: 800 };
const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const at = (x: number, y: number, radius = 10) => [{ position: { x, y }, radius }];
const entry = (label: string) => ({ label, selected: false, choose: () => {} });

const centres = (ring: ReturnType<typeof ringLayout>) =>
  ring === null || ring === "dock" ? [] : ring.petals;
const clearOf = (models: { position: { x: number; y: number }; radius: number }[], scale: number) =>
  models.map(
    (model) => radiusPx(camera, model.radius / scale) + 2 * ring_gap_px + tap_slop_world * scale,
  );

describe("ringLayout", () => {
  // The pill's bottom edge with a two-line instruction: level with the tools, or under them.
  it.each([
    { width: 742, pill_bottom_px: 108 },
    { width: 700, pill_bottom_px: 168 },
  ])("keeps clear of the pill on a $width px board", ({ width, pill_bottom_px }) => {
    for (const y of [60, 100, 140, 180, 220]) {
      for (const petal of centres(ringLayout(at(350, y), camera, { width, height: 800 }, 5))) {
        expect(petal.y - petal_px / 2).toBeGreaterThanOrEqual(pill_bottom_px);
      }
    }
  });

  it("keeps every petal below the turn pill at the top edge", () => {
    for (const y of [20, 100, 160]) {
      for (const petal of centres(ringLayout(at(500, y), camera, size, 5))) {
        expect(petal.y).toBeGreaterThanOrEqual(pill_clear_px);
      }
    }
  });

  it("puts the first petal at 12 o'clock and the rest clockwise", () => {
    const [top, right, bottom, left] = centres(ringLayout(at(500, 400), camera, size, 4));
    expect(top?.x).toBeCloseTo(500);
    expect(top?.y).toBeLessThan(400);
    expect(right?.x).toBeGreaterThan(500);
    expect(bottom?.y).toBeGreaterThan(400);
    expect(left?.x).toBeLessThan(500);
  });

  it("grows the radius with the Unit's on-screen extent", () => {
    const small = centres(ringLayout(at(500, 400, 10), camera, size, 3));
    const big = centres(ringLayout(at(500, 400, 100), camera, size, 3));
    expect(400 - (big[0]?.y ?? 0)).toBeGreaterThan(400 - (small[0]?.y ?? 0));
  });

  it("spreads many petals so they do not overlap", () => {
    const [a, b] = centres(ringLayout(at(500, 400), camera, size, 9));
    const gap = Math.hypot((a?.x ?? 0) - (b?.x ?? 0), (a?.y ?? 0) - (b?.y ?? 0));
    expect(gap).toBeGreaterThanOrEqual(petal_px);
  });

  it("keeps every petal off the Models, near each edge and zoomed in", () => {
    const models = [
      { position: { x: 0, y: 0 }, radius: 20 },
      { position: { x: 40, y: 0 }, radius: 20 },
    ];
    const spots = [
      [55, 400],
      [945, 400],
      [500, 55],
      [500, 650],
      [500, 400],
    ] as const;
    for (const scale of [1, 4]) {
      for (const [x, y] of spots) {
        const view = { scale, offset_x: x, offset_y: y };
        const ring = ringLayout(models, view, size, 5);
        for (const petal of centres(ring)) {
          models.forEach((model, each) => {
            const near = Math.hypot(petal.x - (x + model.position.x * scale), petal.y - y);
            expect(near).toBeGreaterThanOrEqual(petal_px / 2 + (clearOf(models, scale)[each] ?? 0));
          });
          expect(petal.x).toBeGreaterThanOrEqual(petal_px / 2);
          expect(petal.x).toBeLessThanOrEqual(size.width - petal_px / 2);
          expect(petal.y).toBeGreaterThanOrEqual(petal_px / 2);
          expect(petal.y).toBeLessThanOrEqual(size.height - dock_bottom_px);
        }
      }
    }
  });

  it("keeps the ring round about the Unit near an edge, on the arc that fits", () => {
    const ring = centres(ringLayout(at(55, 400), camera, size, 4));
    expect(ring).toHaveLength(4);
    const radii = ring.map((petal) => Math.hypot(petal.x - 55, petal.y - 400));
    expect(Math.max(...radii) - Math.min(...radii)).toBeLessThan(0.01);
  });

  it("falls back to the dock when no ring clears the Unit", () => {
    const huge = ringLayout(at(500, 400, 2000), camera, size, 3);
    expect(huge).toBe("dock");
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
    const box = high === null || high === "dock" ? dockLayout(size, 1).box : high.box;
    expect(cardSpot(box, size).side).toBe("below");
    expect(cardSpot(dockLayout(size, 3).box, size).side).toBe("above");
  });
});

describe("petalsOf", () => {
  const base = {
    actions: ["move", "hold", "close_ranks"] as const,
    sources: [],
    ending: true,
    info: true,
    armed: null,
    coherency: false,
  };
  const move = { kind: "action", action: "move" } as const;

  it("splits Ability into a petal for each place one comes from", () => {
    const petals = petalsOf({
      ...base,
      actions: ["hold", "ability"],
      sources: ["unit", "card"],
      acting: true,
      picking: null,
    });
    expect(petals.slice(1, 3)).toEqual([
      { kind: "ability", source: "unit" },
      { kind: "ability", source: "card" },
    ]);
  });

  it("lists the Actions, then End activation, then info", () => {
    const petals = petalsOf({ ...base, actions: [...base.actions], acting: true, picking: null });
    const kinds = petals.map((petal) => petal.kind);
    expect(kinds).toEqual(["action", "action", "action", "pass", "info"]);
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

  it("shows only the armed Action and info until it is done", () => {
    const from = { ...base, actions: [...base.actions], acting: true, picking: null };
    expect(petalsOf({ ...from, armed: move })).toEqual([move, { kind: "info" }]);
    expect(petalsOf({ ...from, armed: move, coherency: true })).toEqual([
      move,
      { kind: "coherency" },
      { kind: "info" },
    ]);
  });

  it("adds X after Auto coherency once a Leading Model is down", () => {
    const from = { ...base, actions: [...base.actions], acting: true, picking: null };
    expect(petalsOf({ ...from, armed: move, coherency: true, cancel: true })).toEqual([
      move,
      { kind: "coherency" },
      { kind: "cancel" },
      { kind: "info" },
    ]);
  });

  it("puts the turn petals before X while an ability is armed", () => {
    const from = { ...base, actions: [...base.actions], acting: true, picking: null };
    const ability = { kind: "ability", source: "unit" } as const;
    expect(petalsOf({ ...from, armed: ability, turn: 8, cancel: true, info: false })).toEqual([
      ability,
      { kind: "turn", step: -8 },
      { kind: "turn", step: 8 },
      { kind: "cancel" },
    ]);
  });

  it("puts the turn petals after an armed Move, for an oval Base", () => {
    const from = { ...base, actions: [...base.actions], acting: true, picking: null };
    expect(petalsOf({ ...from, armed: move, turn: 8, cancel: true, info: false })).toEqual([
      move,
      { kind: "turn", step: -8 },
      { kind: "turn", step: 8 },
      { kind: "cancel" },
    ]);
  });

  it("adds Auto coherency and X with no Action armed, for an answer that sets Models", () => {
    const from = { ...base, actions: [], acting: false, picking: null, info: false };
    expect(petalsOf({ ...from, coherency: true, cancel: true })).toEqual([
      { kind: "coherency" },
      { kind: "cancel" },
    ]);
  });

  it("ends a pick of abilities with X", () => {
    const picking = [entry("Stim")];
    const from = { ...base, actions: [...base.actions], acting: true, picking, cancel: true };
    expect(petalsOf(from)).toEqual([{ kind: "entry", entry: picking[0] }, { kind: "cancel" }]);
  });

  it("shows no petals while the armed Deploy waits for its spot", () => {
    const armed = { kind: "action", action: "deploy" } as const;
    const from = { ...base, actions: ["deploy" as const], acting: true, picking: null, armed };
    expect(petalsOf({ ...from, placing: true })).toEqual([]);
    expect(petalsOf({ ...from, placing: true, cancel: true })).toEqual([{ kind: "cancel" }]);
    expect(petalsOf(from)).toEqual([armed, { kind: "info" }]);
  });

  it("shows only the armed ability's source", () => {
    const armed = { kind: "ability", source: "card" } as const;
    const from = { ...base, actions: [...base.actions], acting: true, picking: null };
    const sources = ["unit" as const, "card" as const];
    expect(petalsOf({ ...from, sources, armed })).toEqual([armed, { kind: "info" }]);
  });
});

describe("shownAt", () => {
  const move = { kind: "action", action: "move" } as const;
  const numbered = [{ kind: "action", action: "hold" } as const, move, { kind: "info" } as const];
  const shown = [move, { kind: "coherency" } as const, { kind: "info" } as const];

  it("keeps the armed Action's and info's numbers while the others are hidden", () => {
    expect(shownAt(shown, numbered, 1)).toBe(0);
    expect(shownAt(shown, numbered, 2)).toBe(2);
  });

  it("does nothing on the number of a hidden petal, or past the last", () => {
    expect(shownAt(shown, numbered, 0)).toBe(-1);
    expect(shownAt(shown, numbered, 5)).toBe(-1);
  });
});

describe("badgeSpot", () => {
  const half = petal_px / 2;

  it("sits just above the topmost Model, centred over the Unit", () => {
    const models = [...at(480, 400), ...at(520, 440)];
    const spot = badgeSpot(models, camera, size);
    expect(spot?.x).toBeCloseTo(500);
    expect((spot?.y ?? 0) + half).toBeLessThan(400 - radiusPx(camera, 10));
  });

  it("stays below the turn pill and inside the sides", () => {
    expect(badgeSpot(at(500, 40), camera, size)?.y).toBe(pill_clear_px + half);
    expect(badgeSpot(at(2, 400), camera, size)?.x).toBeGreaterThanOrEqual(half);
  });

  it("is nowhere for a Unit panned off the board, or with no Models", () => {
    expect(badgeSpot(at(-50, 400), camera, size)).toBeNull();
    expect(badgeSpot([], camera, size)).toBeNull();
  });
});

describe("ringedModels", () => {
  const model = { position: { x: 1, y: 2 }, base: { circle: { radius: 40 } } };
  const ghost = { at: { x: 30, y: 40 }, base: { circle: { radius: 40 } } };

  it("rings the staged Deploy where it would be set, not the Unit in Reserves", () => {
    expect(ringedModels([], ghost)).toEqual([{ position: ghost.at, radius: 40 }]);
  });

  it("rings the Models on the board, and nothing for a Unit in Reserves", () => {
    expect(ringedModels([model], null)).toEqual([{ position: model.position, radius: 40 }]);
    expect(ringedModels([], null)).toBeNull();
  });
});

describe("deployAnchor", () => {
  const ghost = { at: { x: 30, y: 40 }, base: { circle: { radius: 40 } } };
  const held = deployAnchor(null, { unit: 3, ghost, passing: false });

  it("keeps the ring at the spot while End activation is armed, which drops the Deploy", () => {
    expect(held).toEqual({ unit: 3, ...ghost });
    expect(deployAnchor(held, { unit: 3, ghost: null, passing: true })).toEqual(held);
  });

  it("lets the spot go when the Deploy is dropped or another Unit is selected", () => {
    expect(deployAnchor(held, { unit: 3, ghost: null, passing: false })).toBeNull();
    expect(deployAnchor(held, { unit: 4, ghost: null, passing: true })).toBeNull();
    expect(deployAnchor(held, { unit: null, ghost: null, passing: true })).toBeNull();
  });
});
