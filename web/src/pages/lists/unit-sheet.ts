// The words of a Unit Card's data. Pure, so it tests in node.
import { nameOf } from "../../data/ids";
import type {
  AbilityText,
  UnitProfile,
  Upgrade,
  UpgradeEffect,
  Weapon,
  WeaponId,
  WeaponKeyword,
} from "../../gen/data";

export function rangeText(range: Weapon["range"]): string {
  if ("inches" in range) return `${range.inches}"`;
  return "engagement" in range ? "Engagement" : "Flamer template";
}

export function rateText(rate: Weapon["rate_of_attack"]): string {
  return "dice" in rate ? String(rate.dice) : `Blast template +${rate.blast_template_plus}`;
}

export function keywordText(keyword: WeaponKeyword): string {
  const entries: [string, unknown][] = Object.entries(keyword);
  const [key = "", value] = entries[0] ?? [];
  const parts = [words(key)];
  if (typeof value === "number") parts.push(String(value));
  if ("pierce" in keyword) parts.push(keyword.pierce.tag, String(keyword.pierce.damage));
  if ("burst_fire" in keyword) {
    const { range_inches, rate_of_attack } = keyword.burst_fire;
    parts.push(`${range_inches}"`, String(rate_of_attack));
  }
  return parts.join(" ");
}

/** "flamer_template" as "Flamer template". */
export function words(id: string): string {
  const spaced = id.replaceAll("_", " ");
  return spaced.charAt(0).toUpperCase() + spaced.slice(1);
}

const phases: readonly [AbilityText["phase"], string][] = [
  ["movement", "Movement"],
  ["assault", "Assault"],
  ["combat", "Combat"],
  ["any", "Any phase"],
];

/** Passives, then the Actives and Reactions of each Phase; empty groups are left out. */
export function abilityGroups(
  abilities: readonly AbilityText[],
): { title: string; abilities: AbilityText[] }[] {
  const passive = abilities.filter((ability) => ability.kind === "passive");
  const timed = phases.map(([phase, title]) => ({
    title,
    abilities: abilities.filter((each) => each.kind !== "passive" && each.phase === phase),
  }));
  const groups = [{ title: "Passive", abilities: passive }, ...timed];
  return groups.filter((group) => group.abilities.length > 0);
}

/** The weapons Upgrades give, each with the Upgrade that gives it. */
export function upgradeWeapons(upgrades: readonly Upgrade[]): { weapon: Weapon; from: string }[] {
  return upgrades.flatMap((upgrade) =>
    upgrade.effects.flatMap((effect) => {
      if ("add_weapon" in effect) return [{ weapon: effect.add_weapon, from: upgrade.name }];
      if ("replace_weapon" in effect) {
        return [{ weapon: effect.replace_weapon.weapon, from: upgrade.name }];
      }
      return [];
    }),
  );
}

type WeaponCard = Pick<UnitProfile, "weapons" | "upgrades">;

/** The printed name of a weapon on the card or given by its Upgrades. */
function weaponName(card: WeaponCard, id: WeaponId): string {
  const given = upgradeWeapons(card.upgrades).map((each) => each.weapon);
  return nameOf([...card.weapons, ...given], id) ?? words(id);
}

export function effectText(effect: UpgradeEffect, card: WeaponCard): string {
  if ("add_weapon" in effect) return `Adds ${effect.add_weapon.name}`;
  if ("replace_weapon" in effect) {
    const { replaced, weapon } = effect.replace_weapon;
    return `${weapon.name} replaces ${weaponName(card, replaced)}`;
  }
  if ("add_weapon_keyword" in effect) {
    const { weapon, keyword } = effect.add_weapon_keyword;
    return `${weaponName(card, weapon)} gains ${keywordText(keyword)}`;
  }
  if ("set_surge_tags" in effect) {
    const { weapon, tags } = effect.set_surge_tags;
    return `${weaponName(card, weapon)} Surge against ${tags.map(words).join(", ")}`;
  }
  if ("set_surge_dice" in effect) {
    const { weapon, dice } = effect.set_surge_dice;
    return `${weaponName(card, weapon)} Surge dice ${words(dice)}`;
  }
  if ("add_hit_points" in effect) return `+${effect.add_hit_points} HP`;
  return `Supply ${effect.set_supply}`;
}
