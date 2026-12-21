import { describe, expect, it } from "vitest";
import type { ListInput } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import { heldIn, pickedIn } from "./picked";

const content = {
  faction_cards: [{ id: "zerg_swarm", name: "Zerg Swarm" }],
  creep_cards: [{ id: "reactive_creep", name: "Reactive Creep" }],
  virus_cards: [{ id: "healing_pathogen", name: "Healing Pathogen" }],
  tactical_cards: [{ id: "lair", name: "Lair", cost_gas: 25 }],
  mission_cards: [{ id: "frontlines", name: "Frontlines" }],
  deployment_cards: [{ id: "breach", name: "Breach" }],
} as unknown as ContentData;

const draft = {
  faction_card: "zerg_swarm",
  creep_card: "reactive_creep",
  virus_card: "healing_pathogen",
  tactical_cards: ["lair", "lair"],
  mission_cards: ["frontlines"],
  deployment_cards: ["breach"],
  units: [{}, {}, {}],
} as unknown as ListInput;

describe("what the list holds of a step", () => {
  it("lists each pick with the draft left once it is taken out", () => {
    expect(pickedIn("pregame", draft, content)).toEqual([
      { id: "frontlines", name: "Frontlines", line: "Mission", without: { mission_cards: [] } },
      { id: "breach", name: "Breach", line: "Deployment", without: { deployment_cards: [] } },
    ]);
    expect(pickedIn("tactical", draft, content)).toEqual([
      { id: "lair", name: "Lair ×2", line: "50 gas", without: { tactical_cards: [] } },
    ]);
    expect(pickedIn("faction", draft, content)).toEqual([
      {
        id: "zerg_swarm",
        name: "Zerg Swarm",
        line: "Faction",
        without: { faction_card: null, creep_card: null, virus_card: null },
      },
      {
        id: "reactive_creep",
        name: "Reactive Creep",
        line: "Creep",
        without: { creep_card: null },
      },
      {
        id: "healing_pathogen",
        name: "Healing Pathogen",
        line: "Virus",
        without: { virus_card: null },
      },
    ]);
  });

  it("counts the rows, which for Units are the Units", () => {
    expect(heldIn("tactical", draft, content)).toBe(1);
    expect(heldIn("units", draft, content)).toBe(3);
  });
});
