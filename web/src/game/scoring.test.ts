import { expect, test } from "vitest";
import type { ScoreEntry } from "../gen/engine";
import { tableOf } from "./scoring";

const entry = (round: number, amount: number, supply = false): ScoreEntry => ({
  round,
  amount,
  supply,
  marker: null,
});

test("points are filed under the round they were scored in, split by source", () => {
  const players = [{ score_log: [entry(1, 2), entry(1, 1)] }, { score_log: [entry(2, 3, true)] }];
  expect(tableOf(players)).toEqual([
    { round: 1, mission: [3, 0], supply: [0, 0] },
    { round: 2, mission: [0, 0], supply: [0, 3] },
  ]);
});

test("a game with no points yet has no rows", () => {
  expect(tableOf([{ score_log: [] }, { score_log: [] }])).toEqual([]);
});
