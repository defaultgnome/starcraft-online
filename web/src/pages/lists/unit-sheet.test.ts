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
  const strike = { id: "strike", name: "Strike" } as Weapon;
  const rifle = { id: "c_14_rifle", name: "C-14 Rifle" } as Weapon;
  const rocket = { id: "rocket_launcher", name: "Rocket Launcher" } as Weapon;
  const upgrades = [
    {
      name: "AGG-12",
      effects: [{ replace_weapon: { replaced: "strike", weapon: rifle } }],
    },
    { name: "Rocket", effects: [{ add_weapon: rocket }, { set_supply: 2 }] },
  ] as unknown as Upgrade[];

  it("lists the weapons they give, each with its Upgrade", () => {
    expect(upgradeWeapons(upgrades)).toEqual([
      { weapon: rifle, from: "AGG-12" },
      { weapon: rocket, from: "Rocket" },
    ]);
  });

  const card = { weapons: [strike], upgrades };

  it("words their effects, naming weapons from the card and its Upgrades", () => {
    const effects = upgrades.flatMap((upgrade) => upgrade.effects);
    expect(effects.map((effect) => effectText(effect, card))).toEqual([
      "C-14 Rifle replaces Strike",
      "Adds Rocket Launcher",
      "Supply 2",
    ]);
    expect(effectText({ add_hit_points: 1 }, card)).toBe("+1 HP");
    const keyword = {
      weapon: "c_14_rifle" as const,
      keyword: { anti_evade: 1 },
    };
    expect(effectText({ add_weapon_keyword: keyword }, card)).toBe("C-14 Rifle gains Anti evade 1");
    const tags = {
      weapon: "rocket_launcher" as const,
      tags: ["light" as const],
    };
    expect(effectText({ set_surge_tags: tags }, card)).toBe("Rocket Launcher Surge against Light");
  });
});
