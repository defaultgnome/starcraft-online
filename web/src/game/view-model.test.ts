import { describe, expect, it } from "vitest";
import type { ContentData, UnitProfile } from "../gen/data";
import type { GameView, Unit } from "../gen/engine";
import { formatClock, sidesOf, supplyOf } from "./view-model";

const marine = {
  id: "marine",
  name: "Marine",
  composition: [{ models: 9, cost_minerals: 50 }],
  abilities: [{ name: "Stimpack" }],
  supply: [
    { models_min: 1, supply: 0 },
    { models_min: 4, supply: 1 },
    { models_min: 7, supply: 2 },
  ],
} as unknown as UnitProfile;
const content = { rules_version: "test", units: [marine] } as unknown as ContentData;

function unit(id: number, owner: number, models: number, deployed = true): Unit {
  const model = { position: { x: 0, y: 0 }, base: { circle: { radius: 1 } }, damage: 0 };
  return { id, owner, profile: "marine", deployed, models: Array(models).fill(model) };
}

function view(units: Unit[], decisions: GameView["decisions"] = []): GameView {
  const map = { width: 1, height: 1, terrain: [] };
  return { rules_version: "v2026_12", round: 1, phase: "movement", map, units, decisions };
}

describe("supplyOf", () => {
  it("takes the highest bracket the live models reach", () => {
    expect([0, 3, 4, 6, 7].map((alive) => supplyOf(marine, alive))).toEqual([0, 0, 1, 1, 2]);
  });
});

describe("sidesOf", () => {
  const units = [unit(1, 0, 7), unit(2, 0, 4, false), unit(3, 0, 0), unit(4, 1, 4)];

  it("groups units and counts supply per owner", () => {
    const [own, enemy] = sidesOf(view(units), content, 6);
    expect(own.groups.deployed.map((u) => u.id)).toEqual([1]);
    expect(own.groups.reserved.map((u) => u.id)).toEqual([2]);
    expect(own.groups.destroyed.map((u) => u.id)).toEqual([3]);
    expect(own.groups.destroyed[0]?.state).toBe("off");
    expect(own.fielded_supply).toBe(2);
    expect(own.available_supply).toBe(4);
    expect(enemy.fielded_supply).toBe(1);
  });

  it("keeps a Unit in Reserves, which has no Models yet, at the profile's full strength", () => {
    const [own] = sidesOf(view([unit(5, 0, 0, false)]), content, 6);
    expect(own.groups.destroyed).toEqual([]);
    expect(own.groups.reserved[0]).toMatchObject({ models_alive: 9, supply: 2, state: "normal" });
    expect(own.fielded_supply).toBe(0);
  });

  it("leaves available supply unknown without a maximum", () => {
    expect(sidesOf(view(units), content, null)[0].available_supply).toBeNull();
  });

  it("gives one card per unit profile", () => {
    const [own] = sidesOf(view(units), content, 6);
    expect(own.cards).toEqual([
      { id: "marine", name: "Marine", worth: 50, abilities: ["Stimpack"], status: "ready" },
    ]);
  });

  it("marks the player of the top decision active, and the unit that triggered a reaction", () => {
    const decisions: GameView["decisions"] = [
      { activation: { player: 0 } },
      { reaction_window: { player: 1, trigger_unit: 1 } },
    ];
    const [own, enemy] = sidesOf(view(units, decisions), content, 6);
    expect([own.active, enemy.active]).toEqual([false, true]);
    expect(own.groups.deployed[0]?.state).toBe("active");
  });

  it("refuses a unit the content does not know", () => {
    const stray: Unit = { ...unit(9, 0, 1), profile: "marauder" };
    expect(() => sidesOf(view([stray]), content, 6)).toThrow("marauder");
  });
});

describe("formatClock", () => {
  it("shows minutes and seconds, or a dash when unknown", () => {
    expect([84_000, 5_999, -1, null].map(formatClock)).toEqual(["1:24", "0:05", "0:00", "—"]);
  });
});
