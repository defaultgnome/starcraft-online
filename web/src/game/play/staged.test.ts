import { describe, expect, it } from "vitest";
import { commandOf, defaultStaged, isDefault, type Staged } from "./staged";
import {
  abilityInput,
  activation,
  choice,
  displacement,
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

  it("answers a displacement with the spot, and nothing else", () => {
    const set = { kind: "displace", at: { x: 5, y: 6 } } as const;
    expect(commandOf(set, displacement())).toEqual({ displace: { to: { x: 5, y: 6 } } });
    expect(commandOf(set, activation())).toBeNull();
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

describe("commandOf in the Assault and Combat Phases", () => {
  const aim = {
    unit: 1,
    target: 9,
    weapon: 1,
    spotter: null,
    uses: null,
    target_model: null,
    template_at: null,
  };
  const attack = { ...aim, close_ranks: null, targets: [], flamers: [] };

  it("makes each attack its command, with further batches for ranged only", () => {
    const ranged = { kind: "ranged_attack", ...aim, close_ranks: null } as const;
    const melee = { kind: "close_combat_attack", ...aim, close_ranks: null } as const;
    expect(commandOf(ranged, activation())).toEqual({ ranged_attack: attack });
    expect(commandOf(melee, activation())).toEqual({ close_combat_attack: attack });
    expect(commandOf(ranged, unitTurn(0, "in_action"))).toEqual({ ranged_attack: attack });
    expect(commandOf(melee, unitTurn(0, "in_action"))).toBeNull();
    expect(commandOf(ranged, unitTurn(0, "after_action"))).toBeNull();
  });

  it("sends the Close Ranks with its attack, and never an end alone", () => {
    const path = { leader: 0, to: { x: 1, y: 2 }, waypoints: [], followers: [] };
    const close_ranks = { ...path, facing: null, follower_facings: [], towards: null };
    const melee = { kind: "close_combat_attack", ...aim, close_ranks } as const;
    expect(commandOf(melee, activation())).toEqual({
      close_combat_attack: { ...attack, close_ranks },
    });
    const end = { kind: "close_ranks", unit: 1, leader: 0, to: { x: 1, y: 2 } } as const;
    expect(commandOf(end, activation())).toBeNull();
  });

  it("declares a Charge only with a target", () => {
    const charge = { kind: "declare_charge", unit: 1, leader: 2, targets: [9] } as const;
    expect(commandOf({ ...charge, targets: [9] }, activation())).toEqual({
      declare_charge: { unit: 1, leader: 2, targets: [9], nominated: [] },
    });
    expect(commandOf({ ...charge, targets: [] }, activation())).toBeNull();
  });

  it("makes the Charge move only for the Unit the decision names", () => {
    const decision = { charge_move: { player: 0, unit: 1, distance: 700 } };
    const move = { kind: "charge_move", unit: 1, leader: 0, to: { x: 3, y: 4 } } as const;
    expect(commandOf(move, decision)).toEqual({
      charge_move: {
        to: { x: 3, y: 4 },
        waypoints: [],
        followers: [],
        impact: [],
        facing: null,
        follower_facings: [],
      },
    });
    expect(commandOf({ ...move, unit: 2 }, decision)).toBeNull();
  });

  it("makes a mission action on a Marker", () => {
    const staged = { kind: "mission_action", unit: 1, marker: 2, action: "gather" } as const;
    expect(commandOf(staged, activation())).toEqual({
      mission_action: { unit: 1, marker: 2, kind: "gather" },
    });
  });

  it("removes no more casualties than the decision allows, from its default (C5)", () => {
    const decision = {
      casualties: { player: 0, unit: 1, removable_max: 2, default: [2, 0], eligible: 7 },
    };
    expect(defaultStaged(decision)).toEqual({ kind: "remove_casualties", models: [2, 0] });
    expect(commandOf({ kind: "remove_casualties", models: [2, 0] }, decision)).toEqual({
      remove_casualties: { models: [2, 0] },
    });
    expect(commandOf({ kind: "remove_casualties", models: [0, 1, 2] }, decision)).toBeNull();
    // Picks still owed: nothing to send yet.
    expect(commandOf({ kind: "remove_casualties", models: [2], next: [0] }, decision)).toBeNull();
  });
});

describe("defaultStaged (C5)", () => {
  it("stages a Choice's default and the decline of a reaction", () => {
    expect(defaultStaged(choice("first_activation", 1))).toEqual({ kind: "choose", option: 1 });
    expect(defaultStaged(reactionWindow())).toEqual({ kind: "pass" });
  });

  it("stages nothing where there is no default", () => {
    expect(defaultStaged(draftPick("pick_mission", [3, 4]))).toBeNull();
    expect(defaultStaged(activation())).toBeNull();
    expect(defaultStaged(choice("colour", 1))).toBeNull();
    expect(defaultStaged(unitTurn())).toBeNull();
  });
});

describe("commandOf an Action", () => {
  const to = { x: 900, y: 1500 };
  const path = {
    unit: 1,
    to,
    waypoints: [],
    leader: 2,
    from: null,
    followers: [],
    facing: null,
    follower_facings: [],
    remove_out_of_coherency: false,
  };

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
    const body = {
      unit: 1,
      to,
      waypoints: [],
      leader: 0,
      from,
      followers: [],
      facing: null,
      follower_facings: [],
      remove_out_of_coherency: false,
    };
    expect(commandOf(deploy, activation())).toEqual({
      deploy: { ...body, via: { entry_edge: {} } },
    });
  });

  it("sends nothing with nowhere to come in from", () => {
    expect(commandOf({ ...deploy, from: null }, activation())).toBeNull();
  });
});

describe("commandOf for abilities", () => {
  const used: Staged = {
    kind: "use_ability",
    unit: 1,
    owner: { unit: 1 },
    ability: "orders",
    targets: [{ unit: 2 }],
    payment: [0],
    discounts: [],
    option: 1,
    path: null,
  };

  it("uses an ability as the Unit activates, and around its Action", () => {
    const { kind: _, ...body } = used;
    const command = { use_ability: { ...body, discounts: [], facings: [] } };
    expect(commandOf(used, activation())).toEqual(command);
    expect(commandOf(used, unitTurn(0, "after_action"))).toEqual(command);
    expect(commandOf(used, unitTurn(0, "in_action"))).toBeNull();
    expect(commandOf(used, reactionWindow())).toBeNull();
  });

  it("reacts only in a Reaction Window", () => {
    const react: Staged = {
      kind: "react",
      unit: 1,
      ability: "daeuhl",
      targets: [],
      payment: [2],
      discounts: [],
    };
    expect(commandOf(react, reactionWindow())).toEqual({
      react: { unit: 1, ability: "daeuhl", targets: [], payment: [2], discounts: [] },
    });
    expect(commandOf(react, activation())).toBeNull();
  });

  it("answers an ability input only with what it asks for", () => {
    const empty: Staged = { kind: "ability_input", targets: [], path: null };
    const asking = (kind: string) => ({ ability_input: { player: 0, kind } }) as never;
    expect(commandOf(empty, asking("generic"))).toEqual({
      ability_input: { targets: [], path: null, decline: false },
    });
    expect(commandOf(empty, asking("targets"))).toBeNull();
    expect(commandOf(empty, asking("path"))).toBeNull();
    expect(commandOf({ ...empty, targets: [{ unit: 2 }] }, asking("targets"))).not.toBeNull();
  });
});

describe("commandOf with a turned Model (R-192)", () => {
  const to = { x: 5, y: 6 };

  it("sends the facing of a move, and none when the Unit was not turned", () => {
    const move = { kind: "move", unit: 5, leader: 0, to } as const;
    expect(commandOf(move, activation())).toMatchObject({
      move: { facing: null, follower_facings: [] },
    });
    const turned = { ...move, facing: 12, followers: [{ x: 1, y: 1 }], follower_facings: [3] };
    expect(commandOf(turned, activation())).toMatchObject({
      move: { facing: 12, followers: [{ x: 1, y: 1 }], follower_facings: [3] },
    });
  });

  it("sends the facing of a Run, a Disengage and a Deploy", () => {
    const run = { kind: "run", unit: 5, leader: 0, to, facing: 4 } as const;
    expect(commandOf(run, activation())).toMatchObject({ run: { facing: 4 } });
    const away = { kind: "disengage", unit: 5, leader: 0, to, facing: 60 } as const;
    expect(commandOf(away, activation())).toMatchObject({ disengage: { facing: 60 } });
    const deploy = { kind: "deploy", unit: 5, leader: 0, from: to, to, facing: 8 } as const;
    expect(commandOf(deploy, activation())).toMatchObject({ deploy: { facing: 8 } });
  });
});

describe("isDefault", () => {
  it("tells a decision's default from another staging", () => {
    const start = defaultStaged(choice("first_activation", 1));
    expect(isDefault({ kind: "choose", option: 1 }, start)).toBe(true);
    expect(isDefault({ kind: "choose", option: 0 }, start)).toBe(false);
    expect(isDefault(null, null)).toBe(true);
    expect(isDefault({ kind: "pass" }, null)).toBe(false);
    expect(isDefault({ kind: "pass" }, defaultStaged(reactionWindow()))).toBe(true);
  });
});
