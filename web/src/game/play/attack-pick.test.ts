import { createRoot, flush } from "solid-js";
import { describe, expect, it, type Mock, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { Base, GameView, Model, Point } from "../../gen/engine";
import { engineSpines } from "../board/base-shape";
import { createAttackPick, slid as slidOrNull } from "./attack-pick";

const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      weapons: [
        { id: "rifle", name: "Gauss Rifle", phase: "assault" },
        { id: "nades", name: "Grenades", phase: "assault" },
      ],
      upgrades: [],
    },
  ],
} as unknown as ContentData;
const view = { units: [{ id: 1, owner: 0, profile: "marine" }] } as unknown as GameView;

describe("createAttackPick", () => {
  it("stages a target with the first weapon when the Unit has several", () => {
    const stage = vi.fn();
    const engine = {
      unitWeapons: () => ({
        ok: [
          { weapon: "rifle", upgrade: null, models: 2, usable: true },
          { weapon: "nades", upgrade: null, models: 2, usable: true },
        ],
      }),
      validTargets: () => ({ ok: [{ unit: 8, dice: 6, spotter: null, uses: null }] }),
      eligibleReactions: () => ({ ok: [] }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => view,
        engine: () => engine,
        content: () => content,
        stage,
      });
      pick.start(1, "ranged_attack");
      flush();
      expect(pick.menu()?.rows[0]?.map((entry) => entry.selected)).toEqual([true, false]);
      pick.tap(8);
      expect(stage).toHaveBeenLastCalledWith(expect.objectContaining({ weapon: 0, target: 8 }));
      dispose();
    });
  });
});

describe("createAttackPick with a weapon the engine no longer offers", () => {
  it("leaves it out and arms the next one", () => {
    const validTargets = vi.fn(() => ({ ok: [] }));
    const engine = {
      unitWeapons: () => ({
        ok: [
          { weapon: "rifle", upgrade: null, models: 2, usable: false },
          { weapon: "nades", upgrade: null, models: 2, usable: true },
        ],
      }),
      validTargets,
      eligibleReactions: () => ({ ok: [] }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => view,
        engine: () => engine,
        content: () => content,
        stage: vi.fn(),
      });
      pick.start(1, "ranged_attack");
      flush();
      expect(validTargets).toHaveBeenLastCalledWith(view, 1, 1);
      // One weapon left: no weapons row to choose from.
      expect(pick.menu()?.rows[0]).toEqual([]);
      dispose();
    });
  });
});

describe("a Siege Tank's targeting Reactions", () => {
  const tank = {
    units: [
      {
        id: "tank",
        weapons: [{ id: "cannon", name: "Shock Cannon", phase: "assault" }],
        abilities: [],
        upgrades: [
          { ability: { id: "smart_shells", name: "Smart Shells" }, effects: [] },
          { ability: { id: "shaped_blast", name: "Shaped Blast" }, effects: [] },
        ],
      },
    ],
  } as unknown as ContentData;
  const board = {
    units: [
      { id: 1, owner: 0, profile: "tank" },
      { id: 9, owner: 1, models: [] },
    ],
  } as unknown as GameView;
  const near = { unit: 8, dice: 6, spotter: null, uses: null };
  const far = { unit: 9, dice: 6, spotter: null, uses: "smart_shells" };
  const engaged = { unit: 10, dice: 6, spotter: null, uses: "shaped_blast" };
  const run = (eligible: string[], body: (pick: Pick, stage: Mock) => void) => {
    const stage = vi.fn();
    const engine = {
      unitWeapons: () => ({ ok: [{ weapon: "cannon", upgrade: null, models: 1, usable: true }] }),
      validTargets: () => ({ ok: [near, far, engaged] }),
      eligibleReactions: () => ({
        ok: eligible.map((ability) => ({ owner: { unit: 1 }, ability })),
      }),
      blastCover: () => ({ failure: "no template" }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => board,
        engine: () => engine,
        content: () => tank,
        stage,
      });
      pick.start(1, "ranged_attack");
      flush();
      body(pick, stage);
      dispose();
    });
  };
  type Pick = ReturnType<typeof createAttackPick>;
  const labels = (pick: Pick) =>
    pick
      .menu()
      ?.rows.flat()
      .map((entry) => entry.label);
  const answer = (pick: Pick, label: string) => {
    pick
      .menu()
      ?.rows.flat()
      .find((entry) => entry.label === label)
      ?.choose();
    flush();
  };
  const both = ["smart_shells", "shaped_blast"];

  it("asks Shaped Blast first, and takes no target until answered", () => {
    run(both, (pick, stage) => {
      expect(labels(pick)).toEqual(["Use Shaped Blast", "Don't use Shaped Blast"]);
      expect(pick.tap(9)).toBe(true);
      expect(pick.tap(1)).toBe(false);
      expect(pick.marked()).toEqual([]);
      expect(stage).not.toHaveBeenCalledWith(expect.objectContaining({ target: 9 }));
    });
  });

  it("asks Smart Shells once Shaped Blast is declined", () => {
    run(both, (pick) => {
      answer(pick, "Don't use Shaped Blast");
      expect(labels(pick)).toEqual(["Use Smart Shells", "Don't use Smart Shells"]);
    });
  });

  it("asks nothing more after a yes, and stages what was said yes to", () => {
    run(both, (pick, stage) => {
      answer(pick, "Use Shaped Blast");
      expect(pick.marked()).toEqual([8, 10]);
      pick.tap(10);
      expect(stage).toHaveBeenLastCalledWith(
        expect.objectContaining({ target: 10, uses: "shaped_blast" }),
      );
    });
  });

  it("does not spend the Reaction on a target that needs none", () => {
    run(["smart_shells"], (pick, stage) => {
      answer(pick, "Use Smart Shells");
      pick.tap(8);
      expect(stage).toHaveBeenLastCalledWith(expect.objectContaining({ target: 8, uses: null }));
    });
  });

  it("offers only targets that need no Reaction when both are declined", () => {
    run(both, (pick, stage) => {
      answer(pick, "Don't use Shaped Blast");
      answer(pick, "Don't use Smart Shells");
      expect(pick.marked()).toEqual([8]);
      expect(pick.tap(9)).toBe(false);
      pick.tap(8);
      expect(stage).toHaveBeenLastCalledWith(expect.objectContaining({ target: 8, uses: null }));
    });
  });

  it("asks only the Reactions the engine lists as eligible", () => {
    run(["smart_shells"], (pick, stage) => {
      expect(labels(pick)).toEqual(["Use Smart Shells", "Don't use Smart Shells"]);
      answer(pick, "Use Smart Shells");
      pick.tap(9);
      expect(stage).toHaveBeenLastCalledWith(
        expect.objectContaining({ target: 9, uses: "smart_shells" }),
      );
    });
  });

  it("asks again, with nothing accepted, when another weapon is armed", () => {
    const stage = vi.fn();
    const two = {
      units: [
        {
          id: "tank",
          weapons: [
            { id: "cannon", name: "Shock Cannon", phase: "assault" },
            { id: "gun", name: "Gun", phase: "assault" },
          ],
          abilities: [{ id: "smart_shells", name: "Smart Shells" }],
          upgrades: [],
        },
      ],
    } as unknown as ContentData;
    const engine = {
      unitWeapons: () => ({
        ok: ["cannon", "gun"].map((weapon) => ({ weapon, upgrade: null, models: 1, usable: true })),
      }),
      validTargets: () => ({ ok: [near] }),
      eligibleReactions: () => ({ ok: [{ owner: { unit: 1 }, ability: "smart_shells" }] }),
      blastCover: () => ({ failure: "no template" }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => board,
        engine: () => engine,
        content: () => two,
        stage,
      });
      pick.start(1, "ranged_attack");
      flush();
      answer(pick, "Use Smart Shells");
      answer(pick, "Gun");
      expect(labels(pick)).toEqual(["Use Smart Shells", "Don't use Smart Shells"]);
      answer(pick, "Don't use Smart Shells");
      pick.tap(8);
      expect(stage).toHaveBeenLastCalledWith(expect.objectContaining({ weapon: 1, uses: null }));
      dispose();
    });
  });

  it("says why when the engine cannot list the Reactions", () => {
    const engine = {
      unitWeapons: () => ({ ok: [{ weapon: "cannon", upgrade: null, models: 1, usable: true }] }),
      validTargets: () => ({ ok: [near] }),
      eligibleReactions: () => ({ failure: "The engine could not list them." }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => board,
        engine: () => engine,
        content: () => tank,
        stage: vi.fn(),
      });
      pick.start(1, "ranged_attack");
      flush();
      expect(pick.menu()?.note).toBe("The engine could not list them.");
      dispose();
    });
  });

  it("asks nothing when none is eligible", () => {
    run([], (pick) => {
      expect(pick.marked()).toEqual([8]);
    });
  });
});

/** `slid`, for the cases that have a legal centre. */
function slid(model: Model, radius: number, to: Point): Point {
  const at = slidOrNull(model, radius, to);
  if (at === null) throw new Error("no legal centre");
  return at;
}

const model = (radius: number): Model =>
  ({ position: { x: 1000, y: 1000 }, base: { circle: { radius } }, facing: 0, damage: 0 }) as Model;
const apart = (point: { x: number; y: number }) => (point.x - 1000) ** 2 + (point.y - 1000) ** 2;

type Segment = { a: Point; b: Point };

/** The engine's `int_math.pointSegmentWithin`, in integers. */
function withinOf(point: Point, { a, b }: Segment, distance: number): boolean {
  const [sx, sy] = [b.x - a.x, b.y - a.y];
  const length_squared = sx * sx + sy * sy;
  const along = sx * (point.x - a.x) + sy * (point.y - a.y);
  const squared = distance * distance;
  if (along <= 0) return (point.x - a.x) ** 2 + (point.y - a.y) ** 2 <= squared;
  if (along >= length_squared) return (point.x - b.x) ** 2 + (point.y - b.y) ** 2 <= squared;
  const across = sx * (point.y - a.y) - sy * (point.x - a.x);
  return across * across <= squared * length_squared;
}

/** The engine's `template.coversMost` (R-178) with its shape primitives, ported to integers. */
function engineCovers(m: Model, radius: number, centre: Point): boolean {
  const capsule =
    "circle" in m.base
      ? { ...m.base.circle, half_spine: 0 }
      : "oval" in m.base
        ? m.base.oval
        : m.base.cross;
  const spines = engineSpines(m.base, m.position, m.facing);
  const point = { a: centre, b: centre };
  if (radius >= capsule.radius + capsule.half_spine) {
    const reach = radius - capsule.radius;
    return spines.every((s) => withinOf(s.a, point, reach) && withinOf(s.b, point, reach));
  }
  const reach = capsule.radius - radius;
  return reach >= 0 && spines.some((s) => withinOf(centre, s, reach));
}

describe("engineSpines", () => {
  const at = { x: 1000, y: 1000 };
  const ends = (base: Base, facing: number) =>
    engineSpines(base, at, facing).map((s) => [s.a.x, s.a.y, s.b.x, s.b.y]);

  it("matches the engine's table, truncated alike both ways", () => {
    // directions.zig: step 5 is (57798, 30893) and step 8 (46341, 46341), over 65536.
    expect(ends({ oval: { radius: 79, half_spine: 118 } }, 5)).toEqual([[896, 945, 1104, 1055]]);
    expect(ends({ oval: { radius: 79, half_spine: 118 } }, 8)).toEqual([[917, 917, 1083, 1083]]);
    expect(ends({ cross: { radius: 4, half_spine: 193 } }, 5)).toEqual([
      [830, 910, 1170, 1090],
      [1090, 830, 910, 1170],
    ]);
    expect(ends({ cross: { radius: 4, half_spine: 193 } }, 8)).toEqual([
      [864, 864, 1136, 1136],
      [1136, 864, 864, 1136],
    ]);
  });

  it("truncates negative components toward zero, at steps 20 and 40", () => {
    // Step 20 is (-25080, 60547) over 65536 (quadrant 1, index 4); step 40 is (-46341, -46341).
    expect(ends({ oval: { radius: 79, half_spine: 118 } }, 20)).toEqual([[1045, 891, 955, 1109]]);
    expect(ends({ oval: { radius: 79, half_spine: 118 } }, 40)).toEqual([[1083, 1083, 917, 917]]);
    expect(ends({ cross: { radius: 4, half_spine: 193 } }, 20)).toEqual([
      [1073, 822, 927, 1178],
      [1178, 1073, 822, 927],
    ]);
    expect(ends({ cross: { radius: 4, half_spine: 193 } }, 40)).toEqual([
      [1136, 1136, 864, 864],
      [864, 1136, 1136, 864],
    ]);
  });
});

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

  const shaped = (base: Base, facing: number): Model =>
    ({ position: { x: 1000, y: 1000 }, base, facing, damage: 0 }) as Model;
  const hydralisk: Base = { oval: { radius: 79, half_spine: 118 } };
  const raven: Base = { cross: { radius: 4, half_spine: 193 } };
  const east = { x: 3000, y: 1000 };

  it("keeps an oval wholly inside the template: by reach, not by half its width", () => {
    // The template's centre stays within 250 - 79 of both ends of the spine (1 held back), so
    // the east limit is set by the west end: 882 + 170, where the half width alone allowed 1171.
    expect(slid(shaped(hydralisk, 0), 250, east)).toEqual({ x: 1052, y: 1000 });
  });

  it("turns the oval's region with its facing", () => {
    const turned = slid(shaped(hydralisk, 16), 250, east);
    // The corner of the lens of the two ends, 118 above and below the centre.
    expect(turned.x).toBeGreaterThanOrEqual(1121);
    expect(turned.x).toBeLessThanOrEqual(1123);
    expect(turned.y).toBe(1000);
  });

  it("leaves a point inside the oval's region alone", () => {
    expect(slid(shaped(hydralisk, 0), 250, { x: 1030, y: 1010 })).toEqual({ x: 1030, y: 1010 });
  });

  it("keeps a cross wholly inside the template: within reach of the end of every arm", () => {
    const arms = [
      [807, 1000],
      [1193, 1000],
      [1000, 807],
      [1000, 1193],
    ];
    for (const to of [east, { x: 400, y: 1800 }, { x: 1300, y: 1300 }]) {
      const at = slid(shaped(raven, 0), 250, to);
      for (const [x, y] of arms)
        expect(Math.hypot(at.x - (x ?? 0), at.y - (y ?? 0))).toBeLessThan(246);
    }
  });

  it("slides a small template along an oval's spine, within the width left over", () => {
    // Template 60 across a base 79 wide: its centre stays within 79 - 60 of the spine.
    expect(slid(shaped(hydralisk, 0), 60, east)).toEqual({ x: 1118 + 18, y: 1000 });
  });

  it("keeps a small template within an oval at every facing, by the engine's rule", () => {
    // Template 60 across a base 79 wide: 19 to spare, so a centre always exists.
    for (let facing = 0; facing < 64; facing++) {
      for (let x = 300; x <= 1700; x += 41) {
        for (let y = 300; y <= 1700; y += 43) {
          const m = shaped(hydralisk, facing);
          const at = slidOrNull(m, 60, { x, y });
          expect(at).not.toBeNull();
          expect(engineCovers(m, 60, at as Point)).toBe(true);
        }
      }
    }
  });

  it("never sends a centre the engine's integer rule refuses, at every facing", () => {
    for (const base of [hydralisk, raven]) {
      for (let facing = 0; facing < 64; facing++) {
        for (let x = 300; x <= 1700; x += 41) {
          for (let y = 300; y <= 1700; y += 43) {
            const m = shaped(base, facing);
            const at = slidOrNull(m, 250, { x, y });
            expect(at).not.toBeNull();
            expect(engineCovers(m, 250, at as Point)).toBe(true);
          }
        }
      }
    }
  });

  it("has no centre for a template wider than an oval's width but shorter than its length", () => {
    expect(slidOrNull(shaped({ oval: { radius: 20, half_spine: 200 } }, 0), 100, east)).toBeNull();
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

describe("createAttackPick for a Close Ranks", () => {
  it("stages only with both the Leading Model's end and a target", () => {
    const stage = vi.fn();
    const engine = {
      unitWeapons: () => ({ ok: [{ weapon: "bayonet", upgrade: null, models: 2, usable: true }] }),
      validTargets: () => ({ ok: [{ unit: 8, dice: 4, spotter: null, uses: null }] }),
    } as unknown as Engine;
    const melee = {
      units: [
        {
          id: "marine",
          weapons: [{ id: "bayonet", name: "Bayonet", phase: "combat" }],
          upgrades: [],
          name: "Marine",
        },
      ],
    } as unknown as ContentData;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => view,
        engine: () => engine,
        content: () => melee,
        stage,
      });
      const end = { kind: "close_ranks", unit: 1, leader: 1, to: { x: 5, y: 6 } } as const;
      pick.start(1, "close_combat_attack", true);
      pick.tap(8);
      flush();
      expect(stage).toHaveBeenLastCalledWith(null);
      // The dice are counted from where the Unit will have moved: not known yet.
      expect(pick.badges()).toEqual([]);
      expect(pick.menu()?.rows[1]?.[0]?.label).not.toContain("dice");
      pick.closeRanks(end);
      expect(stage).toHaveBeenLastCalledWith(
        expect.objectContaining({
          kind: "close_combat_attack",
          target: 8,
          close_ranks: {
            leader: 1,
            to: { x: 5, y: 6 },
            waypoints: [],
            followers: [],
            facing: null,
            follower_facings: [],
            towards: null,
          },
        }),
      );
      pick.closeRanks(null);
      expect(stage).toHaveBeenLastCalledWith(null);
      dispose();
    });
  });
});

describe("createAttackPick with a Flamer Template", () => {
  const flaming = {
    units: [
      {
        id: "firebat",
        name: "Firebat",
        weapons: [{ id: "flamethrower", name: "Flamethrower", phase: "assault" }],
        upgrades: [],
      },
    ],
  } as unknown as ContentData;
  const at = (x: number) => ({ position: { x, y: 0 } });
  const board = {
    units: [
      { id: 1, owner: 0, profile: "firebat", models: [at(0), at(900), at(500)] },
      { id: 8, owner: 1, profile: "marine", models: [at(1000)] },
    ],
  } as unknown as GameView;

  // Only Models 0 and 2 act against the target: the first `count` Models would be wrong.
  const flamersFor = (acting: number[], count: number) => {
    const stage = vi.fn();
    const engine = {
      unitWeapons: () => ({
        ok: [{ weapon: "flamethrower", upgrade: null, models: 3, usable: true, flamer_models: 2 }],
      }),
      validTargets: () => ({ ok: [{ unit: 8, dice: 4, spotter: null, uses: null, acting }] }),
      eligibleReactions: () => ({ ok: [] }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => board,
        engine: () => engine,
        content: () => flaming,
        stage,
      });
      pick.start(1, "ranged_attack");
      pick.tap(8);
      flush();
      pick.menu()?.rows[2]?.[count]?.choose();
      dispose();
    });
    return stage.mock.lastCall?.[0]?.flamers;
  };

  it("names a Model that acts against the target, not Model 0", () => {
    expect(flamersFor([1, 2], 1)).toEqual([1]);
  });

  it("takes the acting Models nearest the target first", () => {
    expect(flamersFor([0, 1, 2], 2)).toEqual([1, 2]);
  });
});
