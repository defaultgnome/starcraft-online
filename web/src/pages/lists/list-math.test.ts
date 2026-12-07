import { describe, expect, it } from "vitest";
import type { ContentData, UnitProfile } from "../../gen/data";
import {
  gasFor,
  listProblem,
  name_bytes_max,
  slotsLine,
  stepModels,
  toggled,
  totals,
  units_max,
} from "./list-math";

const marine = {
  id: "marine",
  upgrades: [{ id: "combat_shield", cost_minerals: [10, 20, 30] }],
  composition: [
    { models: 3, cost_minerals: 50 },
    { models: 4, cost_minerals: 60 },
    { models: 9, cost_minerals: 100 },
  ],
  supply: [
    { models_min: 1, supply: 0 },
    { models_min: 4, supply: 1 },
    { models_min: 7, supply: 2 },
  ],
} as unknown as UnitProfile;

const unit = (models: number) => ({ profile: "marine" as const, models, upgrades: [] });

describe("list math", () => {
  it("steps the model count through the card's Composition Options", () => {
    expect([-1, 1, 2, 5].map((by) => stepModels(marine, 4, by))).toEqual([3, 9, 9, 9]);
    expect(stepModels(marine, 3, -1)).toBe(3);
    expect(stepModels(marine, 7, 0)).toBe(3);
  });

  it("totals minerals per Unit and Supply by model bracket", () => {
    expect(totals([unit(3), unit(4), unit(9)], [marine])).toEqual({ minerals: 210, supply: 3 });
  });

  it("adds an upgrade at the cost of the chosen Composition Option", () => {
    const upgraded = { ...unit(4), upgrades: ["combat_shield" as const] };
    expect(totals([upgraded], [marine]).minerals).toBe(80);
  });

  it("adds up the Vespene Gas of the Tactical and Creep Cards", () => {
    const content = {
      tactical_cards: [{ id: "barracks", cost_gas: 30 }],
      creep_cards: [{ id: "malignant_creep", cost_gas: 5 }],
    } as unknown as ContentData;
    const picked = { tactical_cards: ["barracks", "barracks"] as const };
    const gas = (creep_card: "malignant_creep" | null) =>
      gasFor({ tactical_cards: [...picked.tactical_cards], creep_card }, content);
    expect([gas(null), gas("malignant_creep")]).toEqual([60, 65]);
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

  it("totals nothing for an empty list", () => {
    expect(totals([], [marine])).toEqual({ minerals: 0, supply: 0 });
  });

  it("says why a list cannot be saved, up to the server's bounds", () => {
    const full = Array.from({ length: units_max }, () => unit(3));
    expect(listProblem("a".repeat(name_bytes_max), full)).toBeNull();
    expect(listProblem(" ", full)).toBe("Name the list.");
    expect(listProblem("é".repeat(name_bytes_max), full)).toBe("That name is too long.");
    expect(listProblem("a", [])).toBe("Add a Unit.");
    expect(listProblem("a", [...full, unit(3)])).toBe(`A list holds ${units_max} Units at most.`);
  });
});
