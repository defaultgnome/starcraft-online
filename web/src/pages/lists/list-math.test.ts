import { describe, expect, it } from "vitest";
import type { ListInput } from "../../gen/api";
import type { UnitProfile } from "../../gen/data";
import type { Engine } from "../../engine/engine";
import {
  listAdvice,
  listProblem,
  listTotals,
  slotsLine,
  stepModels,
  toggled,
  upgradeCost,
} from "./list-math";
import { list_name_bytes_max, saved_list_units_max } from "../../gen/limits";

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
    expect(slotsLine({ core: 2, elite: 0, support: 1, air: 0, hero: 0 })).toBe(
      "2 core · 1 support",
    );
  });

  it("toggles an upgrade on and off", () => {
    expect(toggled(["a"], "b")).toEqual(["a", "b"]);
    expect(toggled(["a", "b"], "a")).toEqual(["b"]);
  });

  it("says why a list cannot be saved, up to the server's bounds", () => {
    const full = Array.from({ length: saved_list_units_max }, () => unit(3));
    expect(listProblem("a".repeat(list_name_bytes_max), full)).toBeNull();
    expect(listProblem(" ", full)).toBe("Name the list.");
    expect(listProblem("é".repeat(list_name_bytes_max), full)).toBe("That name is too long.");
    expect(listProblem("a", [])).toBe("Add a Unit.");
    expect(listProblem("a", [...full, unit(3)])).toBe(
      `A list holds ${saved_list_units_max} Units at most.`,
    );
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
      },
    ]);
  });

  it("is null before the engine has loaded, and when it refuses", () => {
    expect(listTotals(null, draft, "2026.12.0")).toBeNull();
    const { engine } = fakeEngine({ totals: { failure: "There is no such card." } });
    expect(listTotals(engine, draft, "2026.12.0")).toBeNull();
  });
});

describe("the engine's advice", () => {
  it("asks for a Faction Card first, with no engine call", () => {
    const { engine, asked } = fakeEngine({});
    expect(listAdvice(engine, { ...draft, faction_card: null }, "2026.12.0")).toBe(
      "Choose a Faction Card.",
    );
    expect(asked).toEqual([]);
  });

  it("joins the engine's messages, each once", () => {
    const check = { ok: { messages: ["Too many.", "Too few.", "Too many."] } };
    const { engine } = fakeEngine({ check });
    expect(listAdvice(engine, draft, "2026.12.0")).toBe("Too many. Too few.");
  });

  it("is null for a legal list and before the engine has loaded", () => {
    const { engine } = fakeEngine({ check: { ok: { messages: [] } } });
    expect(listAdvice(engine, draft, "2026.12.0")).toBeNull();
    expect(listAdvice(null, draft, "2026.12.0")).toBeNull();
  });

  it("shows a failure as it is", () => {
    const { engine } = fakeEngine({ check: { failure: "The engine could not read that input." } });
    expect(listAdvice(engine, draft, "2026.12.0")).toBe("The engine could not read that input.");
  });
});
