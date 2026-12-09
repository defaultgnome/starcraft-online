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
