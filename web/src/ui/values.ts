// Pure helpers behind the kit, kept free of the DOM so they test in node.
import type { CustomLimits, EngagementScale, GameResult, Limits } from "../gen/api";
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

/** A player's result, as History lists it and the result screen heads it. */
export const RESULT_LABELS: Record<GameResult, { label: string; tone: string }> = {
  win: { label: "Win", tone: "st-ok" },
  loss: { label: "Loss", tone: "st-lock" },
  draw: { label: "Draw", tone: "t1" },
};

export const SCALE_NAMES: Record<EngagementScale, string> = {
  skirmish: "Skirmish",
  standard: "Standard",
};

/** A Custom table or list is not an Engagement Scale; it has Mineral and Vespene Gas limits. */
export function limitsLabel(limits: Limits): string {
  if ("scale" in limits) return SCALE_NAMES[limits.scale];
  const { minerals_max, gas_max } = limits.custom;
  return `Custom ${minerals_max / 1000}K / ${gas_max}`;
}

/** The scale of a game: null for a Custom one. */
export const scaleLabel = (scale: EngagementScale | null): string =>
  scale === null ? "Custom" : SCALE_NAMES[scale];

/**
 * What a scale allows, for labels only: the lobby does not load the engine. Anything that
 * decides asks the engine (`tableLimits`); `engine.wasm.test.ts` checks these against it.
 */
export const scale_limits: Record<EngagementScale, CustomLimits> = {
  skirmish: { minerals_max: 1000, gas_max: 100 },
  standard: { minerals_max: 2000, gas_max: 200 },
};

/** The Mineral limit of a table or list, for a label. */
export const mineralsLabelOf = (limits: Limits): number =>
  "custom" in limits ? limits.custom.minerals_max : scale_limits[limits.scale].minerals_max;

export const formatMinerals = (minerals: number): string =>
  `${minerals.toLocaleString("en-US")} minerals`;

/** "1 card", "0 cards". */
export function counted(count: number, noun: string): string {
  return `${count} ${noun}${count === 1 ? "" : "s"}`;
}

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
