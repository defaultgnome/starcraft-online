// The words of a Unit Card's data. Pure, so it tests in node.
import type { AbilityText, Weapon, WeaponKeyword } from "../../gen/data";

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
