import { describe, expect, it } from "vitest";
import type { UnitProfile } from "../../gen/data";
import { matches, offered, unitGroups } from "./catalog";

const card = (name: string, slot: string, faction_card_required: string | null = null) =>
  ({ name, slot, faction: "terran", faction_card_required }) as unknown as UnitProfile;

const cards = [
  card("Marine", "core"),
  card("Raynor", "hero", "raynors_raiders"),
  card("Goliath", "support"),
];

describe("the cards a step offers", () => {
  it("hides a card locked to a Faction Card unless that one is chosen", () => {
    const names = (chosen: "raynors_raiders" | null) =>
      offered(cards, "terran", chosen).map((each) => each.name);
    expect(names(null)).toEqual(["Marine", "Goliath"]);
    expect(names("raynors_raiders")).toEqual(["Marine", "Raynor", "Goliath"]);
    expect(offered(cards, "zerg", null)).toEqual([]);
  });

  it("searches the name, whatever the case", () => {
    expect(matches("Goliath", " LIA ")).toBe(true);
    expect(matches("Goliath", "marine")).toBe(false);
    expect(matches("Goliath", "")).toBe(true);
  });

  it("groups Units by Army Slot, hero first, skipping empty slots", () => {
    expect(unitGroups(cards).map((group) => group.slot)).toEqual(["hero", "core", "support"]);
  });

  it("never groups a rockstar Unit: it is collection only", () => {
    const withRockstar = [...cards, card("Tauren Marine", "rockstar")];
    expect(unitGroups(withRockstar).map((group) => group.slot)).not.toContain("rockstar");
  });
});
