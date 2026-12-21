import { describe, expect, it } from "vitest";
import type { ContentData, MissionCard, UnitProfile } from "../gen/data";
import type { Engine } from "../engine/engine";
import type { GameView, SupplyReport, Unit } from "../gen/engine";
import {
  allCardModels,
  allUnitModels,
  formatClock,
  missionChip,
  playersOf,
  reactionNamed,
  type SideCards,
  sidesOf,
  seatsLeftToRight,
} from "./view-model";

const marine = {
  id: "marine",
  name: "Marine",
  faction: "terran",
  composition: [{ models: 9, cost_minerals: 50 }],
  abilities: [{ name: "Stimpack" }],
  upgrades: [{ id: "combat_shield", name: "Combat Shield" }],
  supply: [
    { models_min: 1, supply: 0 },
    { models_min: 4, supply: 1 },
    { models_min: 7, supply: 2 },
  ],
} as unknown as UnitProfile;
const card = (id: string, faction: string, resource: number) =>
  ({
    id,
    name: id,
    faction,
    resource,
    abilities: [{ name: `${id} ability`, text: `${id} text` }],
  }) as const;
const content = {
  rules_version: "2026.12.0",
  units: [marine],
  faction_cards: [card("raynors_raiders", "terran", 2)],
  tactical_cards: [card("barracks", "terran", 1)],
  creep_cards: [{ id: "malignant_creep", name: "Malignant Creep", abilities: [] }],
  virus_cards: [],
} as unknown as ContentData;
const cards: SideCards = {
  faction_card: "raynors_raiders",
  tactical_cards: ["barracks", "barracks"],
  creep_card: "malignant_creep",
  virus_card: null,
};
const none: SideCards = {
  faction_card: null,
  tactical_cards: [],
  creep_card: null,
  virus_card: null,
};
const sides = (shown: GameView, supply: SupplyReport | null, named: number[] = []) =>
  sidesOf(shown, content, supply, [cards, none], named);

/** What the engine would say: the Pool, then a seat's fielded and the Units' Current Supply. */
function report(
  pool: number | null,
  players: [[number, number | null], [number, number | null]],
  units: [number, number][],
): SupplyReport {
  const [first, second] = players;
  return {
    pool,
    players: [
      { fielded: first[0], available: first[1] },
      { fielded: second[0], available: second[1] },
    ],
    units: units.map(([unit, current]) => ({ unit, current })),
  };
}

function unit(id: number, owner: number, models: number, deployed = true): Unit {
  const model = { position: { x: 0, y: 0 }, base: { circle: { radius: 1 } }, damage: 0 };
  const shown = {
    id,
    owner,
    profile: "marine",
    deployed,
    models: Array(models).fill(model),
    upgrades: [],
    damage: 0,
  };
  return shown as unknown as Unit;
}

function view(units: Unit[], decisions: GameView["decisions"] = []): GameView {
  const map = { width: 1, height: 1, terrain: [] };
  const shown = { rules_version: "v2026_12", round: 1, phase: "movement", map, units, decisions };
  return shown as unknown as GameView;
}

describe("playersOf", () => {
  const seat = (victory_points: number, held: object[]) => ({
    victory_points,
    faction_card: "raynors_raiders",
    cards: held.map((ref) => ({ card: ref, exhausted: false, used_game: false })),
  });
  const shown = {
    ...view([]),
    players: [
      seat(3, [
        { faction: "raynors_raiders" },
        { tactical: "barracks" },
        { creep: "malignant_creep" },
      ]),
      seat(0, []),
    ],
  } as unknown as GameView;

  it("takes names from the game, and VP, cards and clock from what is live", () => {
    const [first, second] = playersOf(shown, content, ["Mira", "Vex"], () => [60_000, null]);
    expect(first).toEqual({
      name: "Mira",
      list: "raynors_raiders",
      vp: 3,
      timer_ms: 60_000,
      cards: {
        faction_card: "raynors_raiders",
        tactical_cards: ["barracks"],
        creep_card: "malignant_creep",
        virus_card: null,
      },
    });
    expect(second.timer_ms).toBeNull();
    expect(second.vp).toBe(0);
  });
});

describe("sidesOf", () => {
  const units = [unit(1, 0, 7), unit(2, 0, 4, false), unit(3, 0, 0), unit(4, 1, 4)];

  // Seat 0 fields Unit 1 (Supply 2); Unit 2 waits in Reserves; Seat 1 fields Unit 4.
  const engine_says = report(
    6,
    [
      [2, 4],
      [1, 5],
    ],
    [
      [1, 2],
      [2, 1],
      [3, 0],
      [4, 1],
    ],
  );

  it("groups units and takes supply per owner from the engine", () => {
    const [own, enemy] = sides(view(units), engine_says);
    expect(own.groups.deployed.map((u) => u.id)).toEqual([1]);
    expect(own.groups.reserved.map((u) => u.id)).toEqual([2]);
    expect(own.groups.destroyed.map((u) => u.id)).toEqual([3]);
    expect(own.groups.destroyed[0]?.state).toBe("off");
    expect(own.fielded_supply).toBe(2);
    expect(own.available_supply).toBe(4);
    expect(enemy.fielded_supply).toBe(1);
    expect(own.groups.deployed[0]?.supply).toBe(2);
    expect(own.groups.reserved[0]?.supply).toBe(1);
  });

  it("counts the Units Closed Lists hide", () => {
    const shown = { ...view(units), players: [{}, { reserves_hidden: 2 }] } as unknown as GameView;
    const [own, enemy] = sides(shown, null);
    expect([own.reserves_hidden, enemy.reserves_hidden]).toEqual([0, 2]);
  });

  it("names a burrowed Unit with its status", () => {
    const burrowed = { ...unit(1, 0, 7), statuses: { burrowed: true } } as unknown as Unit;
    const [own] = sides(view([burrowed]), engine_says);
    expect(own.groups.deployed[0]?.name).toBe(`${marine.name} (burrowed)`);
  });

  it("shows what the engine says even where the web's own sum would differ (R-086)", () => {
    // An Advanced Medic counts 0 against the Pool: fielded 0 of a Pool of 6.
    const [own] = sides(
      view(units),
      report(
        6,
        [
          [0, 6],
          [0, 6],
        ],
        [[1, 1]],
      ),
    );
    expect(own.fielded_supply).toBe(0);
    expect(own.available_supply).toBe(6);
    expect(own.groups.deployed[0]?.supply).toBe(1);
  });

  it("never shows less than 0 available", () => {
    const [own] = sides(
      view(units),
      report(
        6,
        [
          [8, -2],
          [0, 6],
        ],
        [],
      ),
    );
    expect(own.available_supply).toBe(0);
  });

  it("knows no Supply before the engine has answered", () => {
    const [own] = sides(view(units), null);
    expect([own.fielded_supply, own.available_supply]).toEqual([null, null]);
    expect(own.groups.deployed[0]?.supply).toBeNull();
  });

  it("carries each Unit's faction, which a data error report names", () => {
    const [own] = sides(view(units), null);
    expect(own.groups.deployed[0]).toMatchObject({ name: "Marine", faction: "terran" });
  });

  it("carries the profile, damage and taken Upgrades the info popover shows", () => {
    const hurt = { ...unit(1, 0, 3), damage: 4, upgrades: ["combat_shield"] } as unknown as Unit;
    const [own] = sides(view([hurt]), null);
    expect(own.groups.deployed[0]).toMatchObject({
      profile: marine,
      damage: 4,
      upgrades: [marine.upgrades[0]],
    });
  });

  it("keeps a Unit in Reserves, which has no Models yet, at the profile's full strength", () => {
    const [own] = sides(
      view([unit(5, 0, 0, false)]),
      report(
        6,
        [
          [0, 6],
          [0, 6],
        ],
        [[5, 2]],
      ),
    );
    expect(own.groups.destroyed).toEqual([]);
    expect(own.groups.reserved[0]).toMatchObject({ models_alive: 9, supply: 2, state: "normal" });
    expect(own.fielded_supply).toBe(0);
  });

  it("counts a Unit's Models out of those its List fields, not the card's largest", () => {
    const waiting = { ...unit(5, 0, 0, false), model_count_starting: 6 };
    const hurt = { ...unit(6, 0, 4), model_count_starting: 6 };
    const [own] = sides(view([waiting, hurt]), null);
    expect(own.groups.reserved[0]).toMatchObject({ models_alive: 6, models_max: 6 });
    expect(own.groups.deployed[0]).toMatchObject({ models_alive: 4, models_max: 6 });
  });

  it("leaves available supply unknown when the Pool is unlimited", () => {
    const unlimited = report(
      null,
      [
        [2, null],
        [1, null],
      ],
      [[1, 2]],
    );
    expect(sides(view(units), unlimited)[0].available_supply).toBeNull();
  });

  it("shows the list's Faction, Tactical and Creep Cards with the resource each gives", () => {
    const [own, enemy] = sides(view(units), engine_says);
    expect(own.cards.map((each) => [each.name, each.worth, each.value])).toEqual([
      ["raynors_raiders", "2 CP", 2],
      ["barracks", "1 CP", 1],
      ["barracks", "1 CP", 1],
      ["Malignant Creep", null, null],
    ]);
    expect(own.cards[0]?.abilities).toEqual([
      { name: "raynors_raiders ability", text: "raynors_raiders text" },
    ]);
    expect(enemy.cards).toEqual([]);
  });

  it("marks the player of the top decision active, and the Units the engine names", () => {
    const decisions: GameView["decisions"] = [
      { activation: { player: 0 } },
      { reaction_window: { player: 1, trigger: { unit_deployed: { unit: 1 } } } },
    ];
    const [own, enemy] = sides(view(units, decisions), engine_says, [1]);
    expect([own.active, enemy.active]).toEqual([false, true]);
    expect(own.groups.deployed[0]?.state).toBe("active");
  });

  it("refuses a unit the content does not know", () => {
    const stray: Unit = { ...unit(9, 0, 1), profile: "marauder" };
    expect(() => sides(view([stray]), null)).toThrow("marauder");
  });
});

describe("reactionNamed", () => {
  const engine = { triggerNamed: () => ({ ok: [1, 4] }) } as unknown as Engine;
  const window: GameView["decisions"] = [
    { reaction_window: { player: 1, trigger: { unit_deployed: { unit: 1 } } } },
  ];

  it("asks the engine for the Units the open Reaction Window's Trigger names", () => {
    expect(reactionNamed(engine, view([], window))).toEqual([1, 4]);
  });

  it("names none without a Reaction Window on top, or before the engine has loaded", () => {
    expect(reactionNamed(engine, view([], [{ activation: { player: 0 } }]))).toEqual([]);
    expect(reactionNamed(null, view([], window))).toEqual([]);
  });
});

describe("formatClock", () => {
  it("shows minutes and seconds, or a dash when unknown", () => {
    expect([84_000, 5_999, -1, null].map(formatClock)).toEqual(["1:24", "0:05", "0:00", "—"]);
  });
});

describe("the preview catalogue", () => {
  it("lists every card of the content data, with its worth", () => {
    expect(allCardModels(content).map((card) => [card.id, card.worth])).toEqual([
      ["raynors_raiders", "2 CP"],
      ["barracks", "1 CP"],
      ["malignant_creep", null],
    ]);
  });

  it("lists every unit profile at full strength, priced by the engine", () => {
    const engine = {
      listTotals: () => ({ ok: { units: [{ supply: 2 }] } }),
    } as unknown as Engine;
    const [shown] = allUnitModels(content, engine);
    expect(shown).toMatchObject({ name: "Marine", models_alive: 9, models_max: 9, supply: 2 });
  });

  it("has no Supply for a profile until the engine has loaded", () => {
    expect(allUnitModels(content, null)[0]?.supply).toBeNull();
  });
});

describe("card status", () => {
  it("reads Exhausted cards from the Game View", () => {
    const held = (ref: object, exhausted: boolean) => ({ card: ref, exhausted, used_game: false });
    const states = [
      held({ faction: "raynors_raiders" }, false),
      held({ tactical: "barracks" }, true),
      held({ tactical: "barracks" }, false),
    ];
    const shown = { ...view([]), players: [{ cards: states }, { cards: [] }] };
    const [own] = sides(shown as unknown as GameView, null);
    expect(own.cards.map((card) => card.status)).toEqual(["ready", "spent", "ready", "ready"]);
    // Two Barracks keep their own place in the player's cards.
    expect(own.cards.map((card) => card.index)).toEqual([0, 1, 2, null]);
  });
});

describe("the Mission chip", () => {
  it("gives the Mission Card's text under its name", () => {
    const mission = {
      name: "Hold",
      parameters_text: "P",
      scoring_text: "S",
      additional_text: "",
    } as unknown as MissionCard;
    expect(missionChip(mission)).toEqual({ name: "Hold", lines: ["P", "S"] });
  });
});

describe("seatsLeftToRight", () => {
  it("puts your own seat on the right, and keeps seat order for a spectator", () => {
    expect([0, 1, null, undefined].map(seatsLeftToRight)).toEqual([
      [1, 0],
      [0, 1],
      [0, 1],
      [1, 0],
    ]);
  });
});
