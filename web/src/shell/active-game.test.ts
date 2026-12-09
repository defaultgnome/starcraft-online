import { expect, test } from "vitest";
import { activeGameNotice, activeGameToOffer } from "./active-game";

test("a finished game that is still offered was lost on time", () => {
  expect(activeGameNotice("finished")).toBe("A game ended on time; you can still play on.");
  expect(activeGameNotice("live")).toBe("You have a game in progress.");
  expect(activeGameNotice(undefined)).toBe("You have a game in progress.");
});

test("your active game is offered everywhere but on its own screen", () => {
  expect(activeGameToOffer(7, "/play")).toBe(7);
  expect(activeGameToOffer(7, "/game/12")).toBe(7);
  expect(activeGameToOffer(7, "/game/7")).toBeNull();
});

test("with no active game, or none read yet, nothing is offered", () => {
  expect(activeGameToOffer(null, "/play")).toBeNull();
  expect(activeGameToOffer(undefined, "/play")).toBeNull();
});
