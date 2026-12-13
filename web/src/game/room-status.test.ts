import { expect, test } from "vitest";
import type { RoomStatus } from "../gen/engine";
import {
  canConcede,
  clockAt,
  outcomeOf,
  playOnOffer,
  rejectionMessage,
  resultLine,
  resultScreenDue,
  reviewLeftMs,
  saveAsk,
  saveOffer,
  takesCommands,
} from "./room-status";

const room: RoomStatus = {
  clock: { remaining_ms: [60_000, 5_000], running: 1 },
  result: null,
  play_on: [false, false],
  untimed: false,
  closed: false,
  save: [false, false],
  saved: false,
  save_offer: 0,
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

test("play on is offered to a seat after a loss on time, until it has agreed", () => {
  expect(playOnOffer(flagged, 1)).toBe("offer");
  expect(playOnOffer({ ...flagged, play_on: [true, false] }, 1)).toBe("opponent_waits");
  expect(playOnOffer({ ...flagged, play_on: [false, true] }, 1)).toBe("waiting");
});

test("no play on for a spectator, another ending, or once it has begun", () => {
  expect(playOnOffer(flagged, null)).toBeNull();
  expect(playOnOffer(room, 0)).toBeNull();
  expect(playOnOffer({ ...room, result: { winner: 0, reason: "concede" } }, 0)).toBeNull();
  expect(playOnOffer({ ...flagged, untimed: true }, 0)).toBeNull();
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

test("a seated player may concede until the game is over, play-on included", () => {
  const playing_on = { ...flagged, untimed: true };
  expect(canConcede(room, false, 1)).toBe(true);
  expect(canConcede(playing_on, false, 1)).toBe(true);
  expect(canConcede(room, false, null)).toBe(false);
  expect(canConcede(flagged, false, 1)).toBe(false);
  expect(canConcede(playing_on, true, 1)).toBe(false);
});

test("the result screen is due with a result, and not while the players play on", () => {
  expect(resultScreenDue(room, false)).toBe(false);
  expect(resultScreenDue(flagged, false)).toBe(true);
  expect(resultScreenDue({ ...flagged, untimed: true }, false)).toBe(false);
  expect(resultScreenDue({ ...flagged, untimed: true }, true)).toBe(true);
});

test("a game takes commands until it ends, play-on included", () => {
  const playing_on = { ...flagged, untimed: true };
  expect(takesCommands(room, false)).toBe(true);
  expect(takesCommands(playing_on, false)).toBe(true);
  expect(takesCommands(flagged, false)).toBe(false);
  expect(takesCommands(room, true)).toBe(false);
});

test("a game closed outside the log is over: no commands, no concede, the result is due", () => {
  const closed = { ...flagged, untimed: true, closed: true };
  expect(takesCommands(closed, false)).toBe(false);
  expect(canConcede(closed, false, 1)).toBe(false);
  expect(resultScreenDue(closed, false)).toBe(true);
});

test("either player saves a casual game; a ranked one waits for the other to agree", () => {
  expect(saveOffer(room, false, 0, false)).toBe("save");
  expect(saveOffer(room, false, 0, true)).toBe("propose");
  const offered: RoomStatus = { ...room, save: [true, false] };
  expect(saveOffer(offered, false, 0, true)).toBe("waiting");
  expect(saveOffer(offered, false, 1, true)).toBe("opponent_waits");
});

test("nothing is saved by a spectator, or once the game has a result or is saved", () => {
  expect(saveOffer(room, false, null, false)).toBeNull();
  expect(saveOffer(flagged, false, 0, false)).toBeNull();
  expect(saveOffer({ ...flagged, untimed: true }, false, 0, false)).toBeNull();
  expect(saveOffer(room, true, 0, false)).toBeNull();
  expect(saveOffer({ ...room, saved: true }, false, 0, false)).toBeNull();
  expect(takesCommands({ ...room, saved: true }, false)).toBe(false);
});

test("a save message says what it answers, so a stale agreement is not a new offer", () => {
  const offered: RoomStatus = { ...room, save: [true, false], save_offer: 7 };
  expect(saveAsk(offered, "opponent_waits")).toEqual({ action: "accept", offer: 7 });
  expect(saveAsk(offered, "waiting")).toEqual({ action: "withdraw", offer: 0 });
  expect(saveAsk(room, "propose")).toEqual({ action: "propose", offer: 0 });
  expect(saveAsk(room, "save")).toEqual({ action: "propose", offer: 0 });
});
