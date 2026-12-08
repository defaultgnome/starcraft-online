import { describe, expect, it } from "vitest";
import type { AbilityText, Upgrade, Weapon } from "../../gen/data";
import {
  abilityGroups,
  effectText,
  keywordText,
  rangeText,
  rateText,
  upgradeWeapons,
} from "./unit-sheet";

const ability = (name: string, kind: AbilityText["kind"], phase: AbilityText["phase"]) =>
  ({ name, kind, phase }) as AbilityText;

describe("a Unit's full data", () => {
  it("words ranges, rates of attack and keywords", () => {
    const ranges: Weapon["range"][] = [{ inches: 12 }, { engagement: {} }, { flamer_template: {} }];
    expect(ranges.map(rangeText)).toEqual(['12"', "Engagement", "Flamer template"]);
    expect(rateText({ dice: 3 })).toBe("3");
    expect(rateText({ blast_template_plus: 1 })).toBe("Blast template +1");
    expect(keywordText({ anti_evade: 1 })).toBe("Anti evade 1");
    expect(keywordText({ bulky: {} })).toBe("Bulky");
    expect(keywordText({ pierce: { tag: "light", damage: 2 } })).toBe("Pierce light 2");
    expect(keywordText({ burst_fire: { range_inches: 6, rate_of_attack: 2 } })).toBe(
      'Burst fire 6" 2',
    );
  });

  it("lists Passives first, then Actives and Reactions by Phase", () => {
    const groups = abilityGroups([
      ability("c", "reaction", "combat"),
      ability("m", "active", "movement"),
      ability("p", "passive", "combat"),
      ability("a", "active", "any"),
    ]);
    expect(groups.map((group) => [group.title, group.abilities.map((each) => each.name)])).toEqual([
      ["Passive", ["p"]],
      ["Movement", ["m"]],
      ["Combat", ["c"]],
      ["Any phase", ["a"]],
    ]);
  });
});

describe("what Upgrades change", () => {
  const rifle = { name: "Rifle" } as Weapon;
  const rocket = { name: "Rocket Launcher" } as Weapon;
  const upgrades = [
    { name: "AGG-12", effects: [{ replace_weapon: { replaced: "Strike", weapon: rifle } }] },
    { name: "Rocket", effects: [{ add_weapon: rocket }, { set_supply: 2 }] },
  ] as unknown as Upgrade[];

  it("lists the weapons they give, each with its Upgrade", () => {
    expect(upgradeWeapons(upgrades)).toEqual([
      { weapon: rifle, from: "AGG-12" },
      { weapon: rocket, from: "Rocket" },
    ]);
  });

  it("words their effects", () => {
    expect(upgrades.flatMap((upgrade) => upgrade.effects).map(effectText)).toEqual([
      "Rifle replaces Strike",
      "Adds Rocket Launcher",
      "Supply 2",
    ]);
    expect(effectText({ add_hit_points: 1 })).toBe("+1 HP");
    const keyword = { weapon: "Rifle", keyword: { anti_evade: 1 } };
    expect(effectText({ add_weapon_keyword: keyword })).toBe("Rifle gains Anti evade 1");
  });
});
