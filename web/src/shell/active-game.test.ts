import { expect, test } from "vitest";
import { activeGameToOffer } from "./active-game";

test("your active game is offered everywhere but on its own screen", () => {
  expect(activeGameToOffer(7, "/play")).toBe(7);
  expect(activeGameToOffer(7, "/game/12")).toBe(7);
  expect(activeGameToOffer(7, "/game/7")).toBeNull();
});

test("with no active game, or none read yet, nothing is offered", () => {
  expect(activeGameToOffer(null, "/play")).toBeNull();
  expect(activeGameToOffer(undefined, "/play")).toBeNull();
});
