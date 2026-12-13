import { describe, expect, it } from "vitest";
import deployment_ids from "../../../../data/deployment_card_id.zig?raw";
import mission_ids from "../../../../data/mission_card_id.zig?raw";
import data from "../../../public/data/data-2026.12.0.json";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { colour_options, draftCard, optionsOf, previewedCard, promptTitle } from "./prompt";
import { choice, draftPick } from "./test-decisions";

const content = data as unknown as ContentData;
const names: [string, string] = ["Mira", "Vex"];
const view = { decisions: [], units: [] } as unknown as GameView;

describe("prompts", () => {
  // The engine's `PlayerColour` (data/player_colour.zig) is `enum { red, blue }`.
  it("pins the Colour options to the engine's enum order", () => {
    expect(colour_options).toEqual(["red", "blue"]);
    expect(labels(choice("colour"))).toEqual(["Red", "Blue"]);
  });

  it("words each Choice", () => {
    expect(labels(choice("draft_control"))).toEqual(["Mission Draft", "Deployment Draft"]);
    expect(labels(choice("first_player_marker"))).toEqual(["Mira", "Vex"]);
    expect(labels(choice("first_activation"))).toEqual(["Mira", "Vex"]);
    // Only while the view names none of the options of an ability's Choice.
    expect(labels(choice("generic"))).toEqual(["Option 1", "Option 2"]);
    expect(labels(choice("claim_marker"))).toEqual(["Claim", "Do not claim"]);
  });

  it("names the Unit and the Mission Marker of a claim", () => {
    const claim: Decision = {
      choice: {
        player: 0,
        option_count: 2,
        option_default: 0,
        kind: "claim_marker",
        unit: 7,
        marker: 1,
      },
    };
    const units = [{ id: 7, profile: "marine" }];
    const marines = { ...view, units } as unknown as GameView;
    expect(promptTitle(claim, content, marines)).toBe("Claim Mission Marker 2 with Marine?");
  });

  it("colours a player's option with the Colour they chose", () => {
    const players = [{ colour: "red" }, { colour: "blue" }];
    const chosen = { ...view, players } as unknown as GameView;
    const colours = (decision: Decision) =>
      optionsOf(decision, names, content, chosen).map((option) => option.colour);
    expect(colours(choice("first_activation"))).toEqual(["red", "blue"]);
    expect(colours(choice("first_player_marker"))).toEqual(["red", "blue"]);
    expect(colours(choice("colour"))).toEqual(["red", "blue"]);
    expect(colours(choice("draft_control"))).toEqual([null, null]);
    expect(colours(draftPick("remove_mission", [1, 0, 1], [1, 0, 1]))).toEqual([
      "blue",
      "red",
      "blue",
    ]);
    expect(colours(draftPick("pick_deployment", [0, 0], [0, 1]))).toEqual(["red", "blue"]);
  });

  it("says each Mission's rounds and supply under its name", () => {
    // Supply Drop: 5 rounds, 6 starting supply, escalation 2.
    const at = content.mission_cards.findIndex((card) => card.id === "supply_drop");
    const [option] = optionsOf(draftPick("pick_mission", [at]), names, content, view);
    expect(option?.detail).toBe("5 rounds\nStarting supply 6\n+2 supply per round");
    expect(option?.mission?.id).toBe("supply_drop");
  });

  it("names each option of an ability's Choice from the chooser's view", () => {
    const named = (choice_options: unknown) =>
      optionsOf(choice("generic"), names, content, {
        units: [{ id: 7, profile: "roach" }],
        players: [
          { cards: [{ card: { tactical: "barracks" } }, { card: { tactical: "academy" } }] },
        ],
        choice_options,
      } as unknown as GameView).map((option) => option.label);
    const barracks = content.tactical_cards.find((card) => card.id === "barracks")?.name;
    const academy = content.tactical_cards.find((card) => card.id === "academy")?.name;
    expect(named([{ ready_card: 0 }, { ready_card: 1 }])).toEqual([
      `Ready ${barracks}`,
      `Ready ${academy}`,
    ]);
    expect(named([{ stay: 7 }, { return_to_reserves: 7 }])).toEqual([
      "Keep Roach on the battlefield",
      "Return Roach to Reserves",
    ]);
  });

  it("names each round effect by its ability and what it is on", () => {
    const effects = [
      { player: 0, owner: { unit: 7 }, ability: "stimpack" },
      { player: 0, owner: { card: 0 }, ability: "daeuhl" },
    ];
    const ordered = {
      units: [{ id: 7, profile: "marine" }],
      players: [{ cards: [{ card: { faction: "daelaam" } }] }],
      effect_options: effects,
    } as unknown as GameView;
    const options = optionsOf(choice("effect_order"), names, content, ordered);
    const daelaam = content.faction_cards.find((card) => card.id === "daelaam");
    const daeuhl = daelaam?.abilities.find((ability) => ability.id === "daeuhl")?.name;
    expect(options.map((option) => option.label)).toEqual([
      "Stimpack (Marine)",
      `${daeuhl} (${daelaam?.name})`,
    ]);
  });

  it("numbers Units of one name apart", () => {
    const stim = (unit: number) => ({ player: 0, owner: { unit }, ability: "stimpack" });
    const marine = (id: number, owner: number) => ({ id, owner, profile: "marine" });
    const twins = {
      units: [marine(3, 1), marine(7, 0), marine(8, 0)],
      effect_options: [stim(7), stim(8)],
    } as unknown as GameView;
    const options = optionsOf(choice("effect_order"), names, content, twins);
    expect(options.map((option) => option.label)).toEqual([
      "Stimpack (Marine 1)",
      "Stimpack (Marine 2)",
    ]);
  });

  // data/data.zig `checkIndexed` orders each table like its id enum: a draft option indexes it.
  it("has every card at the index of its backing int", () => {
    expect(content.mission_cards.map((card) => card.id)).toEqual(enumNames(mission_ids));
    expect(content.deployment_cards.map((card) => card.id)).toEqual(enumNames(deployment_ids));
  });

  it("shows each draft option's card, copies included", () => {
    const [first, second] = content.mission_cards;
    const options = optionsOf(draftPick("remove_mission", [1, 0, 1]), names, content, view);
    expect(options.map((option) => option.label)).toEqual([
      second?.name,
      first?.name,
      second?.name,
    ]);
    const deployment = draftPick("pick_deployment", [0, 0]);
    expect(optionsOf(deployment, names, content, view)[0]?.label).toBe(
      content.deployment_cards[0]?.name,
    );
    expect(promptTitle(deployment, content, view)).toBe("Pick the Deployment");
  });
});

function labels(decision: Decision): string[] {
  return optionsOf(decision, names, content, view).map((option) => option.label);
}

/** The field names of the one `enum` in a Zig source, in order. */
function enumNames(zig: string): string[] {
  const code = zig.replace(/\/\/.*$/gm, "");
  const body = /enum[^{]*\{([^}]*)\}/.exec(code)?.[1] ?? "";
  return body.split(",").flatMap((field) => /^\s*(\w+)\s*$/.exec(field)?.[1] ?? []);
}

describe("draft preview", () => {
  const id = (at: number) => content.deployment_cards[at]?.id;
  const remove = draftPick("remove_deployment", [2, 0]);

  it("maps an option to its Deployment Card, and Mission drafts to none", () => {
    expect(draftCard(remove, content, 0)).toBe(id(2));
    expect(draftCard(remove, content, 1)).toBe(id(0));
    expect(draftCard(remove, content, 5)).toBeNull();
    expect(draftCard(draftPick("pick_mission", [0]), content, 0)).toBeNull();
    expect(draftCard(choice("colour"), content, 0)).toBeNull();
  });

  it("lets hover win over the staged option", () => {
    expect(previewedCard(remove, content, null, null)).toBeNull();
    expect(previewedCard(remove, content, null, 1)).toBe(id(0));
    expect(previewedCard(remove, content, 0, 1)).toBe(id(2));
  });
});
