// VP by round, split into Mission and destroyed Supply, from the engine view's `score_log`.
import type { ScoreEntry } from "../gen/engine";

type Pair = [number, number];

export interface ScoreRow {
  round: number;
  /** Points of each seat. */
  mission: Pair;
  supply: Pair;
}

export function tableOf(players: { score_log: ScoreEntry[] }[]): ScoreRow[] {
  const rows = new Map<number, ScoreRow>();
  players.slice(0, 2).forEach((player, seat) => {
    for (const { round, amount, supply } of player.score_log ?? []) {
      let row = rows.get(round);
      if (!row) {
        row = { round, mission: [0, 0], supply: [0, 0] };
        rows.set(round, row);
      }
      const pair = row[supply ? "supply" : "mission"];
      pair[seat] = (pair[seat] ?? 0) + amount;
    }
  });
  return [...rows.values()].sort((a, b) => a.round - b.round);
}

export interface ScoreBlock {
  /** The Round's number; "Earlier" for points the log does not explain. */
  round: string;
  /** Points of each seat for destroyed Supply, and for objectives. */
  supply: Pair;
  objective: Pair;
}

/** A block for every Round up to `round_now`, then what `unlogged` finds. */
export function blocksOf(players: Totals[], round_now: number): ScoreBlock[] {
  const rows = tableOf(players);
  const last = Math.max(round_now, rows.at(-1)?.round ?? 0);
  const block = (round: string, row: ScoreRow | undefined): ScoreBlock => ({
    round,
    supply: row?.supply ?? [0, 0],
    objective: row?.mission ?? [0, 0],
  });
  const blocks = Array.from({ length: last }, (_, index) =>
    block(
      String(index + 1),
      rows.find((row) => row.round === index + 1),
    ),
  );
  const rest = unlogged(players);
  return rest ? [...blocks, block("Earlier", rest)] : blocks;
}

export interface Objective {
  /** Index of the Mission Marker; null for points that belong to none. */
  marker: number | null;
  points: Pair;
}

/** Mission VP over the whole game by Marker, ascending, with the rest ("Other") last. */
export function objectivesOf(players: { score_log: ScoreEntry[] }[]): Objective[] {
  const byMarker = new Map<number | null, Pair>();
  players.slice(0, 2).forEach((player, seat) => {
    for (const { amount, supply, marker } of player.score_log ?? []) {
      if (supply) continue;
      const pair: Pair = byMarker.get(marker) ?? [0, 0];
      pair[seat === 0 ? 0 : 1] += amount;
      byMarker.set(marker, pair);
    }
  });
  const order = (marker: number | null) => marker ?? Infinity;
  return [...byMarker]
    .filter(([, points]) => points.some((n) => n > 0))
    .sort(([a], [b]) => order(a) - order(b))
    .map(([marker, points]) => ({ marker, points }));
}

interface Totals {
  victory_points: number;
  victory_points_supply: number;
  score_log: ScoreEntry[];
}

/** Points in the totals that the log does not explain (a game saved before the log existed). */
export function unlogged(players: Totals[]): ScoreRow | undefined {
  const row: ScoreRow = { round: 0, mission: [0, 0], supply: [0, 0] };
  players.slice(0, 2).forEach((player, seat) => {
    let logged = 0;
    let loggedSupply = 0;
    for (const { amount, supply } of player.score_log ?? []) {
      logged += amount;
      if (supply) loggedSupply += amount;
    }
    row.supply[seat] = Math.max(0, player.victory_points_supply - loggedSupply);
    row.mission[seat] = Math.max(
      0,
      player.victory_points - player.victory_points_supply - (logged - loggedSupply),
    );
  });
  const any = [...row.mission, ...row.supply].some((n) => n > 0);
  return any ? row : undefined;
}
