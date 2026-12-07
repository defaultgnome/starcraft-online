import { describe, expect, it } from "vitest";
import type { UnitProfile } from "../../gen/data";
import { listProblem, name_bytes_max, stepModels, totals, units_max } from "./list-math";

const marine = {
  id: "marine",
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

const unit = (models: number) => ({ profile: "marine" as const, models });

describe("list math", () => {
  it("steps the model count through the card's Composition Options", () => {
    expect([-1, 1, 2, 5].map((by) => stepModels(marine, 4, by))).toEqual([3, 9, 9, 9]);
    expect(stepModels(marine, 3, -1)).toBe(3);
    expect(stepModels(marine, 7, 0)).toBe(3);
  });

  it("totals minerals per Unit and Supply by model bracket", () => {
    expect(totals([unit(3), unit(4), unit(9)], [marine])).toEqual({ minerals: 210, supply: 3 });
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
