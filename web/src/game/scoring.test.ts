import { expect, test } from "vitest";
import type { ScoreEntry } from "../gen/engine";
import { objectivesOf, tableOf, unlogged } from "./scoring";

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
  const logged = { victory_points: 5, victory_points_supply: 1, score_log: [entry(1, 2)] };
  const none = { victory_points: 0, victory_points_supply: 0, score_log: [] };
  expect(unlogged([logged, none])).toEqual({ round: 0, mission: [2, 0], supply: [1, 0] });
  const explained = { ...logged, victory_points: 2, victory_points_supply: 0 };
  expect(unlogged([explained, none])).toBeUndefined();
});

test("Mission points are summed by Marker, Other last, supply left out", () => {
  const at = (round: number, amount: number, marker: number | null): ScoreEntry => ({
    ...entry(round, amount),
    marker,
  });
  const players = [
    { score_log: [at(2, 1, 3), at(3, 2, 3), at(3, 1, null), entry(3, 5, true)] },
    { score_log: [at(2, 2, 0), at(3, 4, null), { ...at(3, 9, 1), amount: 0 }] },
  ];
  expect(objectivesOf(players)).toEqual([
    { marker: 0, points: [0, 2] },
    { marker: 3, points: [3, 0] },
    { marker: null, points: [1, 4] },
  ]);
});
