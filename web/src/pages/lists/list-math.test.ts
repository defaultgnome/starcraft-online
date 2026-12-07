import { describe, expect, it } from "vitest";
import type { UnitProfile } from "../../gen/data";
import { clampModels, listProblem, name_bytes_max, totals, units_max } from "./list-math";

const marine = {
  id: "marine",
  models_min: 3,
  models_max: 9,
  cost_minerals: 50,
  supply: [
    { models_min: 1, supply: 0 },
    { models_min: 4, supply: 1 },
    { models_min: 7, supply: 2 },
  ],
} as UnitProfile;

const unit = (models: number) => ({ profile: "marine" as const, models });

describe("list math", () => {
  it("clamps the model count to the card", () => {
    expect([1, 5, 12].map((models) => clampModels(marine, models))).toEqual([3, 5, 9]);
  });

  it("totals minerals per Unit and Supply by model bracket", () => {
    expect(totals([unit(3), unit(4), unit(9)], [marine])).toEqual({ minerals: 150, supply: 3 });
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
