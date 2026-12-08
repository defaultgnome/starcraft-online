import { expect, test } from "vitest";
import { shouldEnterGame } from "./enter-game";

const started = { table_id: 1, game_id: 7 };

test("a fresh start sends the player to the game", () => {
  expect(shouldEnterGame(started, "/play", null)).toBe(true);
});

test("already on that game's page: stay", () => {
  expect(shouldEnterGame(started, "/game/7", null)).toBe(false);
});

test("the same start delivered twice (snapshot, then table_started) enters once", () => {
  expect(shouldEnterGame(started, "/play", "7")).toBe(false);
});

test("a newer game enters even after an earlier one", () => {
  expect(shouldEnterGame({ table_id: 2, game_id: 8 }, "/game/7", "7")).toBe(true);
  expect(shouldEnterGame({ table_id: 2, game_id: 8 }, "/play", "7")).toBe(true);
});
