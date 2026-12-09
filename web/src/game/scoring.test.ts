import { expect, test } from "vitest";
import type { ScoreEntry } from "../gen/engine";
import { tableOf, unlogged } from "./scoring";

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

test("points the log does not explain show up as a remainder", () => {
  const players = [
    { victory_points: 5, victory_points_supply: 1, score_log: [entry(1, 2)] },
    { victory_points: 0, victory_points_supply: 0, score_log: [] },
  ];
  expect(unlogged(players)).toEqual({ round: 0, mission: [2, 0], supply: [1, 0] });
  const explained = { ...players[0], victory_points: 2, victory_points_supply: 0 };
  expect(unlogged([explained, players[1]])).toBeUndefined();
});
