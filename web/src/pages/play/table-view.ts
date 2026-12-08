import type { Table, TableSettings } from "../../gen/api";

export type TimerChoice = "none" | "long" | "short" | "custom";

export const timer_minutes = { none: null, long: 90, short: 45 } as const;
/** Bounds of the Custom inputs: the server's (lobby/Lobby.zig). */
export const clock_range_minutes = [1, 600] as const;
export const minerals_range = [1, 100_000] as const;

export const default_settings: TableSettings = {
  scale: "skirmish",
  minerals_limit: 1000,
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

export const resourcesLabel = (minerals: number): string => `${minerals / 1000}K`;

export function mineralsChange(minerals_limit: number) {
  const scale: TableSettings["scale"] = minerals_limit <= 1000 ? "skirmish" : "standard";
  return { minerals_limit, scale };
}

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
