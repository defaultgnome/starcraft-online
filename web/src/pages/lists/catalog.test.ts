import { describe, expect, it } from "vitest";
import type { FactionCard, UnitProfile } from "../../gen/data";
import { infestedTerran, matches, offered, unitGroups } from "./catalog";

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

describe("ASHES OF THE UED", () => {
  const stukov = { abilities: [{ id: "ashes_of_the_ued" }] } as unknown as FactionCard;
  const unit = (faction: string, tags: string[]) =>
    ({ faction, combat_tags: tags }) as unknown as UnitProfile;
  const goliath = unit("terran", ["armoured", "mechanical", "ground"]);
  const marine = unit("terran", ["biological", "light", "ground"]);

  it("offers a Ground Mechanical Terran Unit under Stukov's Forces, not a Marine", () => {
    expect(infestedTerran(goliath, stukov)).toBe(true);
    expect(infestedTerran(marine, stukov)).toBe(false);
  });

  it("offers nothing without the ability, and no Flying or Zerg Unit with it", () => {
    const swarm = { abilities: [{ id: "zerg_creep" }] } as unknown as FactionCard;
    expect(infestedTerran(goliath, swarm)).toBe(false);
    expect(infestedTerran(goliath, undefined)).toBe(false);
    expect(infestedTerran(unit("terran", ["mechanical", "flying"]), stukov)).toBe(false);
    expect(infestedTerran(unit("zerg", ["mechanical", "ground"]), stukov)).toBe(false);
  });
});
