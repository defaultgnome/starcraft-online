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
