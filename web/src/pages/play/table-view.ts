import type { Limits, Table, TableSettings } from "../../gen/api";
import type { CustomLimits } from "../../gen/api";
import {
  list_gas_max,
  list_minerals_max,
  table_clock_minutes_max,
  table_name_bytes_max,
} from "../../gen/limits";
import { mineralsLabelOf } from "../../ui/values";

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
  map: "ashfall_ruins",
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

export function parseInvite(search: string): { id: number; code: string | null } | null {
  const params = new URLSearchParams(search);
  const id = Number(params.get("table"));
  const code = params.get("code");
  return Number.isInteger(id) && id > 0 ? { id, code } : null;
}

export function startHint(table: Table, hosting: boolean): string {
  if (table.seats.some((seat) => !seat)) return "Start unlocks when both seats are filled";
  if (table.status !== "ready") return "Start unlocks when both players are ready";
  return hosting ? "Both players are ready" : "Waiting for the host to start";
}
