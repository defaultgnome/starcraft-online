import { describe, expect, it } from "vitest";
import { commandOf, defaultStaged } from "./staged";
import {
  abilityInput,
  activation,
  choice,
  draftPick,
  reactionWindow,
  unitTurn,
} from "./test-decisions";

describe("commandOf", () => {
  it("makes a pass the command that declines what is asked", () => {
    const pass = { kind: "pass" } as const;
    expect(commandOf(pass, activation())).toEqual({ pass: {} });
    expect(commandOf(pass, unitTurn())).toEqual({ end_activation: {} });
    expect(commandOf(pass, reactionWindow())).toEqual({ decline_reaction: {} });
    expect(commandOf(pass, abilityInput())).toEqual({
      ability_input: { targets: [], path: null, decline: true },
    });
    expect(commandOf(pass, choice("colour"))).toBeNull();
    expect(commandOf(pass, draftPick("pick_mission", [0, 1]))).toBeNull();
  });

  it("answers a Choice and a draft pick with the option", () => {
    const choose = { kind: "choose", option: 1 } as const;
    const pick = { kind: "draft_pick", option: 1 } as const;
    expect(commandOf(choose, choice("colour"))).toEqual({ choose: { option: 1 } });
    expect(commandOf(pick, draftPick("pick_mission", [3, 4]))).toEqual({
      draft_pick: { option: 1 },
    });
    expect(commandOf(choose, draftPick("pick_mission", [3, 4]))).toBeNull();
    expect(commandOf(pick, choice("colour"))).toBeNull();
  });

  it("refuses an option the decision does not have", () => {
    const pick = draftPick("pick_mission", [3, 4]);
    expect(commandOf({ kind: "choose", option: 2 }, choice("colour"))).toBeNull();
    expect(commandOf({ kind: "draft_pick", option: 2 }, pick)).toBeNull();
  });
});

describe("defaultStaged (C5)", () => {
  it("stages a Choice's default and the decline of a reaction", () => {
    expect(defaultStaged(choice("first_player_marker", 1))).toEqual({ kind: "choose", option: 1 });
    expect(defaultStaged(reactionWindow())).toEqual({ kind: "pass" });
  });

  it("stages nothing where there is no default", () => {
    expect(defaultStaged(draftPick("pick_mission", [3, 4]))).toBeNull();
    expect(defaultStaged(activation())).toBeNull();
    expect(defaultStaged(unitTurn())).toBeNull();
  });
});
