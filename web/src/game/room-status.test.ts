import { expect, test } from "vitest";
import type { RoomStatus } from "../gen/engine";
import {
  canConcede,
  clockAt,
  outcomeOf,
  rejectionMessage,
  resultLine,
  reviewLeftMs,
  takesCommands,
} from "./room-status";

const room: RoomStatus = {
  clock: { remaining_ms: [60_000, 5_000], running: 1 },
  result: null,
  closed: false,
  review: null,
};
const flagged: RoomStatus = { ...room, result: { winner: 0, reason: "time" } };
const names: [string, string] = ["Mira", "Vex"];

test("only the running clock counts down from the room's arrival, and stops at zero", () => {
  const state = { room, received_at_ms: 1000 };
  expect(clockAt(state, 3000)).toEqual([60_000, 3_000]);
  expect(clockAt(state, 60_000)).toEqual([60_000, 0]);
});

test("a lost connection freezes the clock until the room is heard from again", () => {
  const state = { room, received_at_ms: 1000 };
  expect(clockAt(state, 9000, 3000)).toEqual([60_000, 3_000]);
  expect(clockAt({ room, received_at_ms: 4000 }, 5000, 3000)).toEqual([60_000, 4_000]);
});

test("a result stops the clock, and a game with no clock has none", () => {
  expect(clockAt({ room: flagged, received_at_ms: 0 }, 3000)).toEqual([60_000, 5_000]);
  expect(clockAt({ room: { ...room, clock: null }, received_at_ms: 0 }, 3000)).toEqual([
    null,
    null,
  ]);
});

test("the score review counts down from the room's arrival, and stops at zero", () => {
  const reviewing = { ...room, review: { ok: [false, false], remaining_ms: 30_000 } };
  const held = { room: reviewing, received_at_ms: 1000 };
  expect(reviewLeftMs(held, 3000)).toBe(28_000);
  expect(reviewLeftMs(held, 60_000)).toBe(0);
  expect(reviewLeftMs({ room, received_at_ms: 1000 }, 3000)).toBeNull();
});

test("the result names the winner and how", () => {
  expect(resultLine({ winner: 0, reason: "time" }, names)).toBe("Mira wins on time.");
  expect(resultLine({ winner: 0, reason: "final_score" }, names)).toBe("Mira wins on VP.");
  expect(resultLine({ winner: 1, reason: "concede" }, names)).toBe("Vex wins by concession.");
  expect(resultLine({ winner: null, reason: "final_score" }, names)).toBe("The game is a draw.");
});

test("the result screen tells a player whether they won; a watcher gets no outcome", () => {
  expect(outcomeOf({ winner: 1, reason: "concede" }, 1)).toBe("win");
  expect(outcomeOf({ winner: 1, reason: "concede" }, 0)).toBe("loss");
  expect(outcomeOf({ winner: null, reason: "final_score" }, 0)).toBe("draw");
  expect(outcomeOf({ winner: 0, reason: "time" }, null)).toBeNull();
});

test("a rejection is one human message", () => {
  expect(rejectionMessage({ engine: "path_too_long" })).toBe(
    "That path is longer than the Unit can move.",
  );
  expect(rejectionMessage({ room: "not_seated" })).toBe("You are not playing this game.");
});

test("a seated player may concede until the game is over", () => {
  expect(canConcede(room, false, 1)).toBe(true);
  expect(canConcede(room, false, null)).toBe(false);
  expect(canConcede(flagged, false, 1)).toBe(false);
  expect(canConcede(room, true, 1)).toBe(false);
});

test("a game takes commands until it has a result or is closed", () => {
  expect(takesCommands(room, false)).toBe(true);
  expect(takesCommands(flagged, false)).toBe(false);
  expect(takesCommands(room, true)).toBe(false);
  expect(takesCommands({ ...room, closed: true }, false)).toBe(false);
});
