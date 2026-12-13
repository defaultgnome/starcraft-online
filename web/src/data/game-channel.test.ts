import { expect, test } from "vitest";
import type { Event, GameView, RoomStatus, ServerMessageRejectReason } from "../gen/engine";
import { gameChannel, type HeldView, resyncs_in_a_row_max } from "./game-channel";

const room: RoomStatus = {
  clock: null,
  result: null,
  play_on: [false, false],
  save: [false, false],
  saved: false,
  save_offer: 0,
  untimed: false,
  closed: false,
  review: null,
};
// The fake engine: an event adds one to the round, and the hash names the round.
const view = (round: number) => ({ round }) as GameView;
const event = {} as Event;

function setup(applyEvents?: () => never) {
  const log: string[] = [];
  const states: HeldView[] = [];
  const rejected: [number, ServerMessageRejectReason][] = [];
  const handler = gameChannel(5, {
    engine: {
      applyEvents:
        applyEvents ??
        ((before, applied) => {
          const after = view(before.round + applied.length);
          return { ok: { view: after, hash: `round ${after.round}` } };
        }),
    },
    now_ms: () => 1234,
    status: (feed) => log.push(feed),
    held: (held) => states.push(held),
    events: (events, ack) => log.push(`${events.length} events, ack ${ack}`),
    rejected: (client_id, reason) => rejected.push([client_id, reason]),
    resync: () => log.push("resync"),
    abandon: () => log.push("abandon"),
  });
  const deliver = (seq: number, type: string, payload: object) =>
    handler.receive({ channel: "game:5", seq, type, payload });
  const events = (seq: number, hash: string, count = 1) =>
    deliver(seq, "events", { events: Array(count).fill(event), hash, ack: null, room });
  const rounds = () => states.map((state) => state.view.round);
  return { handler, log, states, rejected, deliver, events, rounds };
}

test("the channel is named for the game and resets on a view", () => {
  const { handler } = setup();
  expect(handler.name).toBe("game:5");
  expect(handler.resets.has("view")).toBe(true);
});

test("a view makes the feed live and is the state, stamped with its arrival", () => {
  const { deliver, log, states } = setup();
  deliver(3, "view", { view: view(1), room });
  expect(log).toEqual(["live"]);
  expect(states).toEqual([{ view: view(1), room, received_at_ms: 1234 }]);
});

test("events are applied in order to the held view", () => {
  const { deliver, events, rounds, log } = setup();
  deliver(3, "view", { view: view(1), room });
  events(4, "round 3", 2);
  events(5, "round 4");
  expect(rounds()).toEqual([1, 3, 4]);
  expect(log).toEqual(["live", "2 events, ack null", "1 events, ack null"]);
});

test("the round-effect options sent with events land on the applied view", () => {
  const { deliver, states } = setup();
  deliver(3, "view", { view: view(1), room });
  const effect_options = [{ player: 0, owner: { unit: 1 }, ability: "stimpack" }];
  deliver(4, "events", { events: [event], hash: "round 2", ack: null, effect_options, room });
  expect(states.at(-1)?.view.effect_options).toEqual(effect_options);
});

test("the ability Choice options sent with events land on the applied view", () => {
  const { deliver, states } = setup();
  deliver(3, "view", { view: view(1), room });
  const choice_options = [{ stay: 1 }, { return_to_reserves: 1 }];
  const sent = { events: [event], hash: "round 2", ack: null, effect_options: [], choice_options };
  deliver(4, "events", { ...sent, room });
  expect(states.at(-1)?.view.choice_options).toEqual(choice_options);
});

test("a room change keeps the view and takes a seq", () => {
  const { deliver, events, states } = setup();
  deliver(3, "view", { view: view(1), room });
  deliver(4, "room", { room: { ...room, untimed: true } });
  events(5, "round 2");
  expect(states.map((state) => state.room.untimed)).toEqual([false, true, false]);
  expect(states.map((state) => state.view.round)).toEqual([1, 1, 2]);
});

test("a seq gap asks for a new view and ignores the stream until it comes", () => {
  const { deliver, events, rounds, log } = setup();
  deliver(3, "view", { view: view(1), room });
  events(5, "round 2");
  events(6, "round 3");
  deliver(7, "room", { room });
  expect(rounds()).toEqual([1]);
  expect(log).toEqual(["live", "resync"]);
  deliver(7, "view", { view: view(9), room });
  events(8, "round 10");
  expect(rounds()).toEqual([1, 9, 10]);
});

test("a hash mismatch drops the events and asks for a new view", () => {
  const { deliver, events, rounds, log } = setup();
  deliver(0, "view", { view: view(1), room });
  events(1, "round 7");
  expect(rounds()).toEqual([1]);
  expect(log).toEqual(["live", "resync"]);
});

test("a reject reaches the sender whatever the stream is at", () => {
  const { deliver, rejected, log } = setup();
  deliver(0, "reject", { client_id: 2, reason: { room: "not_seated" } });
  expect(rejected).toEqual([[2, { room: "not_seated" }]]);
  expect(log).toEqual([]);
});

test.each(["unknown_channel", "too_many_subscriptions", "room_unavailable"] as const)(
  "a %s refusal makes the feed unavailable",
  (reason) => {
    const { handler, log } = setup();
    handler.refused(reason, true);
    expect(log).toEqual(["unavailable"]);
  },
);

test("a refused command leaves the feed as it is", () => {
  const { handler, log } = setup();
  handler.refused("no_commands", false);
  expect(log).toEqual([]);
});

test("a refused command while subscribed is a rejection, and the feed stays", () => {
  const { handler, deliver, log, rejected } = setup();
  deliver(0, "view", { view: view(1), room });
  handler.refused("room_unavailable", false);
  expect(rejected).toEqual([[0, { room: "unavailable" }]]);
  expect(log).toEqual(["live"]);
});

test("after too many resyncs in a row the feed is given up, once", () => {
  const { deliver, events, log } = setup();
  for (let round = 0; round <= resyncs_in_a_row_max + 1; round += 1) {
    deliver(0, "view", { view: view(1), room });
    events(1, "wrong");
  }
  const tries = Array(resyncs_in_a_row_max).fill(["live", "resync"]).flat();
  expect(log).toEqual([...tries, "live", "out_of_step", "abandon"]);
});

test("an applied update starts the resync count over", () => {
  const { deliver, events, log } = setup();
  for (let round = 0; round <= resyncs_in_a_row_max; round += 1) {
    deliver(0, "view", { view: view(1), room });
    events(1, "round 2");
    events(2, "wrong");
  }
  expect(log).not.toContain("out_of_step");
});

test("an engine that throws is a failure like any other", () => {
  const { deliver, events, log } = setup(() => {
    throw new Error("trap");
  });
  deliver(0, "view", { view: view(1), room });
  events(1, "round 2");
  expect(log).toEqual(["live", "resync"]);
});
