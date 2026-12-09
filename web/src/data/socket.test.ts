import { expect, test } from "vitest";
import { type ChannelHandler, createSocket, type Envelope, parseEnvelope } from "./socket";

class FakeSocket {
  onopen: (() => void) | null = null;
  onmessage: ((event: { data: string }) => void) | null = null;
  onclose: (() => void) | null = null;
  sent: Record<string, unknown>[] = [];
  closed = false;
  send(text: string) {
    this.sent.push(JSON.parse(text));
  }
  close() {
    this.closed = true;
  }
  open() {
    this.onopen?.();
  }
  deliver(envelope: object) {
    this.onmessage?.({ data: JSON.stringify(envelope) });
  }
  drop() {
    this.onclose?.();
  }
}

function setup() {
  const sockets: FakeSocket[] = [];
  const timers: { run: () => void; delay_ms: number; cancelled: boolean }[] = [];
  const log: string[] = [];
  const clock = { now_ms: 0 };
  const socket = createSocket({
    connect: () => {
      const fake = new FakeSocket();
      sockets.push(fake);
      return fake as never;
    },
    schedule: (run, delay_ms) => {
      const timer = { run, delay_ms, cancelled: false };
      timers.push(timer);
      return () => {
        timer.cancelled = true;
      };
    },
    now_ms: () => clock.now_ms,
    onConnection: (connection) => log.push(connection),
    onRetry: () => log.push("retry"),
  });
  return { socket, sockets, timers, log, clock };
}

function recorder(name: string, resets: string[] = []) {
  const received: Envelope[] = [];
  const refusals: string[] = [];
  const handler: ChannelHandler = {
    name,
    resets: new Set(resets),
    receive: (envelope) => received.push(envelope),
    refused: (reason) => refusals.push(reason),
  };
  return { handler, received, refusals };
}

const message = (channel: string, seq: number, type = "online") => ({
  channel,
  seq,
  type,
  payload: {},
});

test("subscribe sends at once when open, else on open; frames carry seq 0", () => {
  const { socket, sockets } = setup();
  socket.subscribe(recorder("lobby").handler);
  expect(sockets[0]?.sent).toEqual([]);
  sockets[0]?.open();
  expect(sockets[0]?.sent).toEqual([
    { channel: "lobby", seq: 0, type: "subscribe", payload: { last_seq: 0 } },
  ]);
  socket.subscribe(recorder("game:1").handler);
  expect(sockets[0]?.sent[1]).toEqual({
    channel: "game:1",
    seq: 0,
    type: "subscribe",
    payload: { last_seq: 0 },
  });
});

test("a second handler for one channel is a bug", () => {
  const { socket } = setup();
  socket.subscribe(recorder("lobby").handler);
  expect(() => socket.subscribe(recorder("lobby").handler)).toThrow();
});

test("resubscribe after a drop carries the highest seq per channel", () => {
  const { socket, sockets, timers } = setup();
  socket.subscribe(recorder("lobby").handler);
  socket.subscribe(recorder("game:2").handler);
  sockets[0]?.open();
  sockets[0]?.deliver(message("lobby", 1));
  sockets[0]?.deliver(message("lobby", 5)); // a gap is normal
  sockets[0]?.deliver(message("game:2", 3));
  sockets[0]?.drop();
  timers[0]?.run();
  sockets[1]?.open();
  expect(sockets[1]?.sent).toEqual([
    { channel: "lobby", seq: 0, type: "subscribe", payload: { last_seq: 5 } },
    { channel: "game:2", seq: 0, type: "subscribe", payload: { last_seq: 3 } },
  ]);
});

test("old and repeated seqs are dropped", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby");
  socket.subscribe(lobby.handler);
  sockets[0]?.open();
  for (const seq of [4, 4, 3, 5]) sockets[0]?.deliver(message("lobby", seq));
  expect(lobby.received.map((envelope) => envelope.seq)).toEqual([4, 5]);
});

test("a reset message sets last_seq even downward", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby", ["snapshot"]);
  socket.subscribe(lobby.handler);
  sockets[0]?.open();
  sockets[0]?.deliver(message("lobby", 40));
  sockets[0]?.deliver(message("lobby", 3, "snapshot"));
  sockets[0]?.deliver(message("lobby", 4));
  sockets[0]?.deliver(message("lobby", 2));
  expect(lobby.received.map((envelope) => envelope.seq)).toEqual([40, 3, 4]);
});

test("malformed frames and unknown channels are ignored", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby");
  socket.subscribe(lobby.handler);
  sockets[0]?.open();
  sockets[0]?.onmessage?.({ data: "nope" });
  sockets[0]?.deliver(message("game:9", 1));
  expect(lobby.received).toEqual([]);
});

test("backoff doubles; only a connection that stayed up resets it", () => {
  const { sockets, timers, log, clock } = setup();
  sockets[0]?.drop();
  timers[0]?.run();
  sockets[1]?.open();
  sockets[1]?.deliver(message("lobby", 1)); // a snapshot, then closed at once
  clock.now_ms += 1000;
  sockets[1]?.drop();
  timers[1]?.run();
  sockets[2]?.open();
  sockets[2]?.drop();
  expect(timers.map((timer) => timer.delay_ms)).toEqual([1000, 2000, 4000]);
  timers[2]?.run();
  sockets[3]?.open();
  clock.now_ms += 10_000;
  sockets[3]?.drop();
  expect(timers[3]?.delay_ms).toBe(1000);
  expect(log.filter((entry) => entry === "retry")).toHaveLength(3);
});

test("onRetry runs before each reconnect", () => {
  const { sockets, timers, log } = setup();
  sockets[0]?.drop();
  expect(log).toEqual(["connecting", "reconnecting"]);
  timers[0]?.run();
  expect(log).toEqual(["connecting", "reconnecting", "retry"]);
  expect(sockets).toHaveLength(2);
});

test("unsubscribe is sent once and not resent after a reconnect", () => {
  const { socket, sockets, timers } = setup();
  const off = socket.subscribe(recorder("game:1").handler);
  sockets[0]?.open();
  off();
  off();
  expect(sockets[0]?.sent.map((frame) => frame.type)).toEqual(["subscribe", "unsubscribe"]);
  expect(sockets[0]?.sent[1]).toEqual({
    channel: "game:1",
    seq: 0,
    type: "unsubscribe",
    payload: {},
  });
  sockets[0]?.drop();
  timers[0]?.run();
  sockets[1]?.open();
  expect(sockets[1]?.sent).toEqual([]);
});

test("refused notices reach the handler; two reasons also forget the subscription", () => {
  const { socket, sockets, timers } = setup();
  const game = recorder("game:1");
  const chat = recorder("chat:1");
  const lobby = recorder("lobby");
  for (const r of [game, chat, lobby]) socket.subscribe(r.handler);
  sockets[0]?.open();
  const refused = (channel: string, reason: string) =>
    sockets[0]?.deliver({ channel, seq: 0, type: "refused", payload: { reason } });
  refused("game:1", "unknown_channel");
  refused("chat:1", "too_many_subscriptions");
  refused("lobby", "no_commands");
  expect(game.refusals).toEqual(["unknown_channel"]);
  expect(chat.refusals).toEqual(["too_many_subscriptions"]);
  expect(lobby.refusals).toEqual(["no_commands"]);
  expect(game.received).toEqual([]);
  sockets[0]?.drop();
  timers[0]?.run();
  sockets[1]?.open();
  expect(sockets[1]?.sent.map((frame) => frame.channel)).toEqual(["lobby"]);
});

test("a refusal with an unknown reason is ignored", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby");
  socket.subscribe(lobby.handler);
  sockets[0]?.open();
  sockets[0]?.deliver({ channel: "lobby", seq: 0, type: "refused", payload: { reason: "x" } });
  expect(lobby.refusals).toEqual([]);
});

test("a handler that throws does not break delivery", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby");
  socket.subscribe({
    ...lobby.handler,
    receive: (envelope) => {
      if (envelope.seq === 1) throw new Error("bad payload");
      lobby.received.push(envelope);
    },
  });
  sockets[0]?.open();
  sockets[0]?.deliver(message("lobby", 1));
  sockets[0]?.deliver(message("lobby", 2));
  expect(lobby.received.map((envelope) => envelope.seq)).toEqual([2]);
});

test("nothing is delivered after close", () => {
  const { socket, sockets } = setup();
  const lobby = recorder("lobby");
  socket.subscribe(lobby.handler);
  sockets[0]?.open();
  socket.close();
  sockets[0]?.deliver(message("lobby", 1));
  expect(lobby.received).toEqual([]);
});

test("send is false unless open, and sends a command frame", () => {
  const { socket, sockets } = setup();
  expect(socket.send("game:1", "command", { client_id: 1 })).toBe(false);
  sockets[0]?.open();
  expect(socket.send("game:1", "command", { client_id: 1 })).toBe(true);
  expect(sockets[0]?.sent[0]).toEqual({
    channel: "game:1",
    seq: 0,
    type: "command",
    payload: { client_id: 1 },
  });
  sockets[0]?.drop();
  expect(socket.send("game:1", "command", {})).toBe(false);
});

test("close cancels the retry and stops reconnecting", () => {
  const { socket, sockets, timers } = setup();
  sockets[0]?.drop();
  socket.close();
  expect(timers[0]?.cancelled).toBe(true);
  expect(sockets[0]?.closed).toBe(true);
  const other = setup();
  other.socket.close();
  other.sockets[0]?.drop();
  expect(other.timers).toEqual([]);
});

test("delays double from 1s and cap at 30s", () => {
  const { sockets, timers } = setup();
  for (let i = 0; i < 8; i += 1) {
    sockets[i]?.drop();
    timers[i]?.run();
  }
  expect(timers.map((timer) => timer.delay_ms)).toEqual([
    1000, 2000, 4000, 8000, 16000, 30000, 30000, 30000,
  ]);
});

test("a reject is outside the stream: delivered at seq 0, last_seq unmoved", () => {
  const { socket, sockets } = setup();
  const game = recorder("game:1");
  socket.subscribe(game.handler);
  sockets[0]?.open();
  sockets[0]?.deliver(message("game:1", 7, "events"));
  sockets[0]?.deliver(message("game:1", 0, "reject"));
  sockets[0]?.deliver(message("game:1", 7, "events"));
  expect(game.received.map((envelope) => envelope.type)).toEqual(["events", "reject"]);
});

test("an unavailable room refuses and forgets the subscription", () => {
  const { socket, sockets, timers } = setup();
  const game = recorder("game:1");
  socket.subscribe(game.handler);
  sockets[0]?.open();
  sockets[0]?.deliver({
    channel: "game:1",
    seq: 0,
    type: "refused",
    payload: { reason: "room_unavailable" },
  });
  expect(game.refusals).toEqual(["room_unavailable"]);
  sockets[0]?.drop();
  timers[0]?.run();
  sockets[1]?.open();
  expect(sockets[1]?.sent).toEqual([]);
});

test("a room refusing a command leaves a subscribed channel subscribed", () => {
  const { socket, sockets } = setup();
  const game = recorder("game:1", ["view"]);
  socket.subscribe(game.handler);
  sockets[0]?.open();
  sockets[0]?.deliver(message("game:1", 0, "view"));
  sockets[0]?.deliver({
    channel: "game:1",
    seq: 0,
    type: "refused",
    payload: { reason: "room_unavailable" },
  });
  expect(game.refusals).toEqual(["room_unavailable"]);
  socket.resubscribe("game:1");
  expect(sockets[0]?.sent.map((sent) => sent.type)).toEqual(["subscribe", "subscribe"]);
});

test("resubscribe asks the server again with the last seq", () => {
  const { socket, sockets } = setup();
  socket.subscribe(recorder("game:1").handler);
  sockets[0]?.open();
  sockets[0]?.deliver(message("game:1", 4));
  socket.resubscribe("game:1");
  socket.resubscribe("game:2");
  expect(sockets[0]?.sent.slice(1)).toEqual([
    { channel: "game:1", seq: 0, type: "subscribe", payload: { last_seq: 4 } },
  ]);
});

test("only well-formed envelopes parse", () => {
  const good = '{"channel":"lobby","seq":1,"type":"online","payload":{"count":2}}';
  expect(parseEnvelope(good)?.type).toBe("online");
  expect(parseEnvelope("nope")).toBeNull();
  expect(parseEnvelope('{"channel":"lobby","seq":-1,"type":"online","payload":{}}')).toBeNull();
  expect(parseEnvelope('{"channel":"lobby","type":"online","payload":{}}')).toBeNull();
  expect(parseEnvelope('{"channel":"lobby","seq":1,"type":"online"}')).toBeNull();
});
