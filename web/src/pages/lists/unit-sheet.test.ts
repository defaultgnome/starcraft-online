import { describe, expect, it } from "vitest";
import type { AbilityText, UnitProfile, Upgrade, Weapon } from "../../gen/data";
import {
  abilityGroups,
  carriedBy,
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

describe("a Unit as its taken Upgrades leave it", () => {
  const weapon = (id: string) => ({ id, name: id, keywords: [], surge_tags: [] }) as unknown;
  const upgrade = (name: string, effects: object[], specialist = false) =>
    ({ name, specialist, effects }) as unknown as Upgrade;
  const profile = {
    hit_points: 2,
    weapons: [weapon("strike"), weapon("c_14_rifle")],
  } as unknown as UnitProfile;
  const shown = (taken: Upgrade[], models = 6) =>
    carriedBy(profile, taken, models).weapons.map((row) => [row.weapon.id, row.from]);
  const replace = { replace_weapon: { replaced: "strike", weapon: weapon("bayonet") } };

  it("is the printed card when none is taken", () => {
    expect(carriedBy(profile, [], 6).hit_points).toBe(2);
    expect(shown([])).toEqual([
      ["strike", null],
      ["c_14_rifle", null],
    ]);
  });

  it("adds Hit Points and weapons, and drops the weapon traded by every Model", () => {
    const taken = [
      upgrade("Foam", [{ add_hit_points: 1 }]),
      upgrade("Bayonet", [replace]),
      upgrade("Rocket", [{ add_weapon: weapon("rocket_launcher") }], true),
    ];
    expect(carriedBy(profile, taken, 6).hit_points).toBe(3);
    expect(shown(taken)).toEqual([
      ["c_14_rifle", null],
      ["bayonet", "Bayonet"],
      ["rocket_launcher", "Rocket"],
    ]);
  });

  it("keeps the weapon a Specialist trades, which the other Models still carry", () => {
    expect(shown([upgrade("AGG", [replace], true)]).map(([id]) => id)).toEqual([
      "strike",
      "c_14_rifle",
      "bayonet",
    ]);
  });

  it("drops the traded weapon once only Specialist Models are left", () => {
    const agg = upgrade("AGG", [replace], true);
    const rocket = upgrade("Rocket", [{ add_weapon: weapon("rocket_launcher") }], true);
    const ids = (taken: Upgrade[], models: number) => shown(taken, models).map(([id]) => id);
    expect(ids([agg], 1)).toEqual(["c_14_rifle", "bayonet"]);
    expect(ids([agg, agg], 2)).not.toContain("strike");
    // The one Model left is the earlier Specialist's, so nobody trades (R-045).
    expect(ids([rocket, agg], 1)).toContain("strike");
  });

  it("changes a weapon's keywords and Surge, even one a later Upgrade brings", () => {
    const taken = [
      upgrade("Laser", [
        { add_weapon_keyword: { weapon: "rocket_launcher", keyword: { bulky: {} } } },
        { set_surge_tags: { weapon: "c_14_rifle", tags: ["light"] } },
        { set_surge_dice: { weapon: "c_14_rifle", dice: "d6" } },
      ]),
      upgrade("Rocket", [{ add_weapon: weapon("rocket_launcher") }]),
    ];
    const [, rifle, rocket] = carriedBy(profile, taken, 6).weapons;
    expect(rifle?.weapon).toMatchObject({ surge_tags: ["light"], surge_dice: "d6" });
    expect(rocket?.weapon.keywords).toEqual([{ bulky: {} }]);
  });
});
