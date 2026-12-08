import { describe, expect, it } from "vitest";
import type { ArmyList } from "../../gen/api";
import { savePlan } from "./save-plan";

const list = (id: number, name: string) => ({ id, name }) as ArmyList;

describe("what Save writes", () => {
  it("saves a blank name as Untitled", () => {
    const plan = savePlan("  ", undefined, [list(1, "Rush")]);
    expect(plan).toEqual({ name: "Untitled", target: undefined, doomed: [], asks: false });
  });

  it("writes over a list of the same name, after asking", () => {
    const plan = savePlan("", undefined, [list(4, "Untitled")]);
    expect(plan).toEqual({ name: "Untitled", target: 4, doomed: [], asks: true });
  });

  it("keeps the edited list and removes the one it is renamed onto", () => {
    const lists = [list(1, "Rush"), list(2, "Turtle")];
    expect(savePlan(" Turtle ", 1, lists)).toEqual({
      name: "Turtle",
      target: 1,
      doomed: [2],
      asks: true,
    });
  });

  it("does not ask about the list's own name", () => {
    const plan = savePlan("Rush", 1, [list(1, "Rush")]);
    expect(plan).toEqual({ name: "Rush", target: 1, doomed: [], asks: false });
  });

  it("leaves one list where several already share the name", () => {
    const lists = [list(1, "Rush"), list(2, "Rush "), list(3, "rush")];
    expect(savePlan("Rush", undefined, lists)).toEqual({
      name: "Rush",
      target: 1,
      doomed: [2],
      asks: true,
    });
  });
});
