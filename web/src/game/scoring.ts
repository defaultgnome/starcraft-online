// VP scored so far this session, by round, split into Mission and destroyed Supply. The engine
// view keeps only totals, so the rounds come from the `victory_points_scored` events seen live.
import type { Event } from "../gen/engine";

type Pair = [number, number];

export interface ScoreRow {
  round: number;
  /** Points of each seat. */
  mission: Pair;
  supply: Pair;
}

export interface Ledger {
  round: number;
  rows: ScoreRow[];
}

export const emptyLedger = (round: number): Ledger => ({ round, rows: [] });

/** `viewRound` is the round of the view now: a resync can skip `round_started`. */
export function addScores(ledger: Ledger, events: Event[], viewRound: number): Ledger {
  // The ledger's round is stale after a resync; rounds are consecutive, so trust the batch.
  const started = events.find((event) => "round_started" in event);
  let round = started ? started.round_started.round - 1 : viewRound;
  const rows = ledger.rows.map((row) => ({
    ...row,
    mission: [...row.mission] as Pair,
    supply: [...row.supply] as Pair,
  }));
  for (const event of events) {
    if ("round_started" in event) round = event.round_started.round;
    if (!("victory_points_scored" in event)) continue;
    const { player, amount, supply } = event.victory_points_scored;
    if (player !== 0 && player !== 1) continue;
    let row = rows.find((kept) => kept.round === round);
    if (!row) {
      row = { round, mission: [0, 0], supply: [0, 0] };
      rows.push(row);
    }
    row[supply ? "supply" : "mission"][player] += amount;
  }
  return { round, rows };
}

/** Totals from the view that the ledger has no round for: scored before this page was opened. */
export function unseenOf(
  ledger: Ledger,
  players: { victory_points: number; victory_points_supply: number }[],
): { mission: Pair; supply: Pair } {
  const seen = tableOf(ledger);
  const sum = (seat: 0 | 1, key: "mission" | "supply") =>
    seen.reduce((total, row) => total + row[key][seat], 0);
  const left = (seat: 0 | 1): Pair => {
    const total = players[seat]?.victory_points ?? 0;
    const supply = players[seat]?.victory_points_supply ?? 0;
    return [total - supply - sum(seat, "mission"), supply - sum(seat, "supply")];
  };
  const [a, b] = [left(0), left(1)];
  return { mission: [a[0], b[0]], supply: [a[1], b[1]] };
}

export const tableOf = (ledger: Ledger): ScoreRow[] =>
  [...ledger.rows].sort((a, b) => a.round - b.round);
