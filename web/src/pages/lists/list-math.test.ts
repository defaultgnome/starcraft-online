import { describe, expect, it } from "vitest";
import type { ListInput } from "../../gen/api";
import type { UnitProfile } from "../../gen/data";
import type { Engine } from "../../engine/engine";
import {
  listCheck,
  listTotals,
  slotCounts,
  slotsLine,
  stepModels,
  toggled,
  upgradeCost,
} from "./list-math";

const marine = {
  id: "marine",
  upgrades: [{ id: "combat_shield", cost_minerals: [10, 20, 30] }],
  composition: [
    { models: 3, cost_minerals: 50 },
    { models: 4, cost_minerals: 60 },
    { models: 9, cost_minerals: 100 },
  ],
} as unknown as UnitProfile;

const unit = (models: number) => ({ profile: "marine" as const, models, upgrades: [] });

const draft: ListInput = {
  name: "a",
  faction: "terran",
  limits: { scale: "standard" },
  units: [unit(3)],
  faction_card: "raynors_raiders",
  tactical_cards: ["barracks"],
  creep_card: null,
  virus_card: null,
  mission_cards: [],
  deployment_cards: [],
};

/** An engine that records what it was asked and answers as told. */
function fakeEngine(answers: { totals?: unknown; check?: unknown }) {
  const asked: unknown[] = [];
  const engine = {
    listTotals: (input: unknown) => {
      asked.push(input);
      return answers.totals;
    },
    validateList: (input: unknown) => {
      asked.push(input);
      return answers.check;
    },
  } as unknown as Engine;
  return { engine, asked };
}

describe("list math", () => {
  it("steps the model count through the card's Composition Options", () => {
    expect([-1, 1, 2, 5].map((by) => stepModels(marine, 4, by))).toEqual([3, 9, 9, 9]);
    expect(stepModels(marine, 3, -1)).toBe(3);
    expect(stepModels(marine, 7, 0)).toBe(3);
  });

  it("reads an upgrade's printed price for the chosen Composition Option", () => {
    expect([3, 4, 9, 5].map((models) => upgradeCost(marine, models, "combat_shield"))).toEqual([
      10, 20, 30, 0,
    ]);
    expect(upgradeCost(marine, 3, "unknown")).toBe(0);
  });

  it("names the Army Slots a card opens", () => {
    const slots = { core: 2, elite: 0, support: 1, hero: 0, rockstar: 0 };
    expect(slotsLine(slots)).toBe("2 core · 1 support");
  });

  it("toggles an upgrade on and off", () => {
    expect(toggled(["a"], "b")).toEqual(["a", "b"]);
    expect(toggled(["a", "b"], "a")).toEqual(["b"]);
  });
});

describe("the engine's totals", () => {
  const totals = { minerals_spent: 50, minerals_max: 2000, supply: 0, units: [] };

  it("asks with the draft and the content's Rules Version, and returns what is ok", () => {
    const { engine, asked } = fakeEngine({ totals: { ok: totals } });
    expect(listTotals(engine, draft, "2026.12.0")).toBe(totals);
    expect(asked).toEqual([
      {
        rules_version: "v2026_12",
        table_settings: { scale: "standard" },
        units: draft.units,
        tactical_cards: ["barracks"],
        creep_card: null,
        virus_card: null,
      },
    ]);
  });

  it("is null before the engine has loaded, and when it refuses", () => {
    expect(listTotals(null, draft, "2026.12.0")).toBeNull();
    const { engine } = fakeEngine({ totals: { failure: "There is no such card." } });
    expect(listTotals(engine, draft, "2026.12.0")).toBeNull();
  });
});

describe("the engine's check", () => {
  it("is asked without a Faction Card too, and not before the engine has loaded", () => {
    const check = { report: {}, messages: [] };
    const { engine, asked } = fakeEngine({ check: { ok: check } });
    const answer = listCheck(engine, { ...draft, faction_card: null }, "2026.12.0");
    expect(answer).toEqual({ check, failure: null });
    expect(asked).toMatchObject([{ list: { faction_card: null } }]);
    expect(listCheck(null, draft, "2026.12.0")).toEqual({ check: null, failure: null });
  });

  it("returns the report, or the engine's failure as it is", () => {
    const check = { report: {}, messages: [] };
    expect(listCheck(fakeEngine({ check: { ok: check } }).engine, draft, "2026.12.0").check).toBe(
      check,
    );
    const failed = fakeEngine({ check: { failure: "The engine could not read that input." } });
    expect(listCheck(failed.engine, draft, "2026.12.0")).toEqual({
      check: null,
      failure: "The engine could not read that input.",
    });
    expect(listCheck(null, draft, "2026.12.0")).toEqual({ check: null, failure: null });
  });
});

describe("slot counts", () => {
  it("lists the slots that are open or used", () => {
    const zero = { core: 0, elite: 0, support: 0, hero: 0, rockstar: 0 };
    const counts = slotCounts({
      slots_used: { ...zero, core: 3, hero: 1 },
      slots_open: { ...zero, core: 6, support: 2, hero: 1 },
    });
    expect(counts).toEqual([
      { slot: "core", used: 3, open: 6 },
      { slot: "support", used: 0, open: 2 },
      { slot: "hero", used: 1, open: 1 },
    ]);
  });
});
