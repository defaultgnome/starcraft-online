// Pure helpers behind the kit, kept free of the DOM so they test in node.
import type { EngagementScale } from "../gen/api";
import type { Faction } from "../gen/data";

export type FactionChoice = Faction | "random";

export const FACTIONS: readonly Faction[] = ["terran", "zerg", "protoss"];

export const FACTION_NAMES: Record<FactionChoice, string> = {
  terran: "Terran",
  zerg: "Zerg",
  protoss: "Protoss",
  random: "Random",
};

/** What each Faction pays abilities with (rules 10.5.1). */
export const RESOURCE_NAMES: Record<Faction, string> = {
  terran: "CP",
  zerg: "BM",
  protoss: "PE",
};

export const SCALE_NAMES: Record<EngagementScale, string> = {
  skirmish: "Skirmish",
  standard: "Standard",
};

export const formatMinerals = (minerals: number): string =>
  `${minerals.toLocaleString("en-US")} minerals`;

export function parseFaction(stored: string | null): Faction {
  return FACTIONS.find((faction) => faction === stored) ?? "terran";
}

export function pickRandomFaction(random: () => number = Math.random): Faction {
  return FACTIONS[Math.floor(random() * FACTIONS.length)] ?? "terran";
}

export function initials(name: string): string {
  const [first = "", second] = name.trim().split(/\s+/);
  const letters = second === undefined ? first.slice(0, 2) : first.charAt(0) + second.charAt(0);
  return letters.toUpperCase() || "?";
}

export function sliderPercent(value: number, min: number, max: number): number {
  if (max <= min) return 0;
  return Math.min(100, Math.max(0, ((value - min) / (max - min)) * 100));
}
