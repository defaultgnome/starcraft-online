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

describe("commandOf an Action", () => {
  const to = { x: 900, y: 1500 };
  const path = { unit: 1, to, waypoints: [], leader: 2, from: null, followers: [] };

  it("holds, and sends a path with no waypoints or followers (R-001)", () => {
    expect(commandOf({ kind: "hold", unit: 1 }, activation())).toEqual({ hold: { unit: 1 } });
    for (const kind of ["move", "run", "disengage"] as const) {
      const command = commandOf({ kind, unit: 1, leader: 2, to }, unitTurn(0, "before_action"));
      expect(command).toEqual({ [kind]: { ...path, via: { entry_edge: {} } } });
    }
  });

  it("answers only an activation, or that Unit's Turn before its Action", () => {
    const hold = { kind: "hold", unit: 1 } as const;
    expect(commandOf(hold, unitTurn(0, "after_action"))).toBeNull();
    expect(commandOf({ kind: "hold", unit: 2 }, unitTurn(0, "before_action"))).toBeNull();
    expect(commandOf(hold, choice("colour"))).toBeNull();
  });
});

describe("commandOf a Deploy", () => {
  const to = { x: 900, y: 337 };
  const from = { x: 900, y: -63 };
  const deploy = { kind: "deploy", unit: 1, leader: 0, from, to } as const;

  it("comes in over an Entry Edge, leaving the Followers to the engine", () => {
    const body = { unit: 1, to, waypoints: [], leader: 0, from, followers: [] };
    expect(commandOf(deploy, activation())).toEqual({
      deploy: { ...body, via: { entry_edge: {} } },
    });
  });

  it("sends nothing with nowhere to come in from", () => {
    expect(commandOf({ ...deploy, from: null }, activation())).toBeNull();
  });
});
