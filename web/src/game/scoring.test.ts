import { expect, test } from "vitest";
import type { Event } from "../gen/engine";
import { addScores, emptyLedger, tableOf, unseenOf } from "./scoring";

const scored = (player: number, amount: number, supply = false): Event => ({
  victory_points_scored: { player, amount, supply },
});

test("points are filed under the round they were scored in", () => {
  let ledger = emptyLedger(1);
  ledger = addScores(
    ledger,
    [scored(0, 2), { round_started: { round: 2 } }, scored(1, 3, true)],
    2,
  );
  expect(tableOf(ledger)).toEqual([
    { round: 1, mission: [2, 0], supply: [0, 0] },
    { round: 2, mission: [0, 0], supply: [0, 3] },
  ]);
});

test("a round scored twice in a batch adds up", () => {
  const ledger = addScores(emptyLedger(3), [scored(0, 1), scored(0, 2), scored(1, 1, true)], 3);
  expect(tableOf(ledger)).toEqual([{ round: 3, mission: [3, 0], supply: [0, 1] }]);
});

test("a game with no points yet has no rows", () => {
  expect(tableOf(emptyLedger(1))).toEqual([]);
});

test("points the ledger did not see are the totals less what it saw", () => {
  const ledger = addScores(emptyLedger(3), [scored(0, 1), scored(1, 1, true)], 3);
  const players = [
    { victory_points: 5, victory_points_supply: 1 },
    { victory_points: 3, victory_points_supply: 2 },
  ];
  expect(unseenOf(ledger, players)).toEqual({ mission: [3, 1], supply: [1, 1] });
});

test("a round the view moved to without a round_started is followed", () => {
  const ledger = addScores(emptyLedger(1), [scored(0, 2)], 4);
  expect(tableOf(ledger)).toEqual([{ round: 4, mission: [2, 0], supply: [0, 0] }]);
  expect(ledger.round).toBe(4);
});

test("a stale ledger round is ignored when the batch starts a round", () => {
  const ledger = addScores(emptyLedger(1), [scored(0, 2), { round_started: { round: 4 } }], 4);
  expect(tableOf(ledger)).toEqual([{ round: 3, mission: [2, 0], supply: [0, 0] }]);
});
