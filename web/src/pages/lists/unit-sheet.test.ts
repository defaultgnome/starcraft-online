import { describe, expect, it } from "vitest";
import type { AbilityText, Weapon } from "../../gen/data";
import { abilityGroups, keywordText, rangeText, rateText } from "./unit-sheet";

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
