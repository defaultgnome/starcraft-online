import type { Limits, Table, TableSettings } from "../../gen/api";
import type { CustomLimits } from "../../gen/api";
import {
  list_gas_max,
  list_minerals_max,
  table_clock_minutes_max,
  table_name_bytes_max,
} from "../../gen/limits";
import type { Faction } from "../../gen/data";
import { FACTION_NAMES, formatMinerals, mineralsLabelOf } from "../../ui/values";

export type TimerChoice = "none" | "long" | "short" | "custom";

export const timer_minutes = { none: null, long: 90, short: 45 } as const;
/** Bounds of the Custom inputs: the maxima are the server's. */
export const clock_range_minutes = [1, table_clock_minutes_max] as const;
export const minerals_range = [1, list_minerals_max] as const;
export const gas_range = [0, list_gas_max] as const;

/** Whether a table name is within the server's bound, which counts bytes, not characters. */
export function nameFits(name: string): boolean {
  return new TextEncoder().encode(name).length <= table_name_bytes_max;
}

/** The longest prefix of `name` that fits the bound, never cutting a character in two. */
export function fitName(name: string): string {
  let kept = "";
  for (const character of name) {
    if (!nameFits(kept + character)) break;
    kept += character;
  }
  return kept;
}

export const default_settings: TableSettings = {
  limits: { scale: "skirmish" },
  clock_minutes: timer_minutes.short,
  ranked: false,
  map: "hollowmere_divide",
  private: false,
};

export function timerChoice(clock_minutes: number | null): TimerChoice {
  if (clock_minutes === null) return "none";
  if (clock_minutes === timer_minutes.long) return "long";
  return clock_minutes === timer_minutes.short ? "short" : "custom";
}

export function timerLabel(clock_minutes: number | null): string {
  const names = { none: "No limit", long: "Long", short: "Short" };
  const choice = timerChoice(clock_minutes);
  return choice === "custom" ? `${clock_minutes} min` : names[choice];
}

export type SizeChoice = "1k" | "2k" | "custom";

export const size_limits: Record<Exclude<SizeChoice, "custom">, Limits> = {
  "1k": { scale: "skirmish" },
  "2k": { scale: "standard" },
};

export function sizeChoice(limits: Limits): SizeChoice {
  if ("custom" in limits) return "custom";
  return limits.scale === "skirmish" ? "1k" : "2k";
}

/**
 * The limits a table has after the host picks `choice`. Custom starts from `custom_start` (the
 * engine's answer for the current limits); with none yet, the limits stay.
 */
export function limitsFor(
  choice: SizeChoice,
  current: Limits,
  custom_start: CustomLimits | null,
): Limits {
  if (choice !== "custom") return size_limits[choice];
  return custom_start ? { custom: custom_start } : current;
}

/** The Mineral limit of the table, as "1K". */
export const resourcesLabel = (limits: Limits): string => `${mineralsLabelOf(limits) / 1000}K`;

export function parseWhole(text: string, [min, max]: readonly [number, number]): number | null {
  const value = Number(text);
  return Number.isInteger(value) && value >= min && value <= max ? value : null;
}

export function tableOf(tables: readonly Table[], user_id: number | null): Table | null {
  if (user_id === null) return null;
  return tables.find((table) => table.seats.some((seat) => seat?.user.id === user_id)) ?? null;
}

export function matchTables(tables: readonly Table[], query: string): Table[] {
  const needle = query.trim().toLowerCase();
  return tables.filter((table) => table.name.toLowerCase().includes(needle));
}

/** Only a private table has a code. */
export function inviteQuery(table_id: number, code: string | null): string {
  const params = new URLSearchParams({ table: String(table_id) });
  if (code) params.set("code", code);
  return `?${params}`;
}

export function inviteLink(
  origin: string,
  play_path: string,
  table_id: number,
  code: string | null,
): string {
  return `${origin}${play_path}${inviteQuery(table_id, code)}`;
}

export function listLine(list: { name: string; minerals: number; faction: Faction }): string {
  return `${list.name} · ${formatMinerals(list.minerals)} · ${FACTION_NAMES[list.faction]}`;
}

/** The seat line at a table opened from a saved game. */
export function savedSideLine(faction: Faction | undefined): string {
  const name = faction ? `${FACTION_NAMES[faction]} · ` : "";
  return `${name}the saved game's list`;
}

/** The lists a table offers: its scale's, or, at a Custom table, all. */
export function listsFor<List extends { limits: Limits }>(
  lists: readonly List[],
  limits: Limits,
): List[] {
  if ("custom" in limits) return [...lists];
  return lists.filter((list) => "scale" in list.limits && list.limits.scale === limits.scale);
}

/**
 * Whether the table the player was at has gone. `undefined`: the tables are not known. A table
 * that started is gone too, but its players go to the game.
 */
export function tableClosed(
  before_id: number | null | undefined,
  now_id: number | null | undefined,
  started_id: number | null,
): boolean {
  return typeof before_id === "number" && now_id === null && started_id !== before_id;
}

export function parseInvite(search: string): { id: number; code: string | null } | null {
  const params = new URLSearchParams(search);
  const id = Number(params.get("table"));
  const code = params.get("code");
  return Number.isInteger(id) && id > 0 ? { id, code } : null;
}

/**
 * Whether the match settings are fixed for this player, and the note that tells a ready lock
 * apart from merely not hosting.
 */
export function settingsLock(
  table: { seats: readonly ({ ready: boolean } | null)[] } | null,
  hosting: boolean,
): { locked: boolean; note: string | null } {
  const ready = table?.seats.some((seat) => seat?.ready) ?? false;
  const note = ready ? "Match settings are locked while a player is ready" : null;
  return { locked: ready || !hosting, note };
}

export function startHint(table: Table, hosting: boolean): string {
  if (table.seats.some((seat) => !seat)) return "Start unlocks when both seats are filled";
  if (table.status !== "ready") return "Start unlocks when both players are ready";
  return hosting ? "Both players are ready" : "Waiting for the host to start";
}
