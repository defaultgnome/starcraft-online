import type { Record as GameRecord } from "../../gen/api";

export function winRate(record: GameRecord): string {
  return record.games === 0 ? "—" : `${Math.floor((record.wins / record.games) * 100)}%`;
}

const month = new Intl.DateTimeFormat("en", { month: "long", year: "numeric", timeZone: "UTC" });

export function joined(at_s: number): string {
  return month.format(at_s * 1000);
}

const ago = new Intl.RelativeTimeFormat("en", { numeric: "auto" });
const units = [
  ["year", 365],
  ["month", 30],
  ["week", 7],
] as const;

export function lastSeen(at_s: number | null, now_s: number): string {
  if (at_s === null) return "—";
  const days = Math.max(0, Math.floor((now_s - at_s) / 86_400));
  const [unit, size] = units.find(([, length]) => days >= length) ?? (["day", 1] as const);
  return ago.format(-Math.floor(days / size), unit);
}
