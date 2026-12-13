import type { NoticeReason } from "../gen/engine";

export type Connection = "connecting" | "open" | "reconnecting";
export type RefusedReason = NoticeReason;
export interface Envelope {
  channel: string;
  seq: number;
  type: string;
  payload: object;
}
export type SocketLike = Pick<WebSocket, "onopen" | "onmessage" | "onclose" | "send" | "close">;

export interface ChannelHandler {
  /** `lobby`, `game:${id}`, `chat:${id}`. */
  name: string;
  /** Types that carry the whole state: they reset `last_seq` (the server may have restarted). */
  resets: ReadonlySet<string>;
  receive(envelope: Envelope): void;
  /** `ended`: the channel is no longer subscribed. */
  refused(reason: RefusedReason, ended: boolean): void;
}

export interface SocketOptions {
  connect: () => SocketLike;
  /** Runs `run` after `delay_ms`; returns the way to cancel. */
  schedule: (run: () => void, delay_ms: number) => () => void;
  /** The clock, in milliseconds. */
  now_ms: () => number;
  onConnection: (connection: Connection) => void;
  /** Before each reconnect (the server drops the sockets of ended sessions: ask who we are). */
  onRetry: () => void;
}

export interface Socket {
  /** Returns the way to unsubscribe. One handler per channel per tab: a second one throws. */
  subscribe(handler: ChannelHandler): () => void;
  /** `false` unless the socket is open. */
  send(
    channel: string,
    type: "command" | "play_on" | "save" | "review_ok",
    payload: object,
  ): boolean;
  /** Asks for a subscribed channel's catch-up again: its handler missed something. */
  resubscribe(channel: string): void;
  /** Stops for good: no reconnect. Subscriptions stay as they were. */
  close(): void;
}

const reconnect_delay_ms_first = 1000;
/** Soft limit: a long outage retries at this pace. */
const reconnect_delay_ms_max = 30_000;

/** A connection that stayed up this long was healthy: the next drop starts the backoff over. */
const stable_ms_min = 10_000;

export function backoffDelay_ms(attempt: number): number {
  return Math.min(reconnect_delay_ms_first * 2 ** attempt, reconnect_delay_ms_max);
}

/** `null` unless the text has the shape of an envelope. */
export function parseEnvelope(text: string): Envelope | null {
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    return null;
  }
  if (typeof value !== "object" || value === null) return null;
  const { channel, seq, type, payload } = value as Record<string, unknown>;
  if (typeof channel !== "string" || typeof type !== "string") return null;
  if (typeof seq !== "number" || !Number.isInteger(seq) || seq < 0) return null;
  if (typeof payload !== "object" || payload === null) return null;
  return { channel, seq, type, payload };
}

/** Whether the server did not subscribe the channel: then a reconnect must not resend it. */
const refusal_ends_subscription: Record<RefusedReason, boolean> = {
  unknown_channel: true,
  too_many_subscriptions: true,
  room_unavailable: true,
  no_commands: false,
};

function isRefusedReason(value: unknown): value is RefusedReason {
  return typeof value === "string" && Object.hasOwn(refusal_ends_subscription, value);
}

interface LinkEvents {
  opened(): void;
  received(envelope: Envelope): void;
}

interface Subscription {
  handler: ChannelHandler;
  last_seq: number;
  /** A subscribe is out and its catch-up has not come. */
  asking: boolean;
}

export function createSocket(options: SocketOptions): Socket {
  const subscriptions = new Map<string, Subscription>();
  const link = createLink(options, {
    opened: () => {
      for (const [name, subscription] of subscriptions) ask(name, subscription);
    },
    received: (envelope) => deliver(envelope),
  });

  const ask = (name: string, subscription: Subscription) => {
    subscription.asking = true;
    link.transmit(name, "subscribe", { last_seq: subscription.last_seq });
  };

  const refuse = (envelope: Envelope, subscription: Subscription) => {
    const { reason } = envelope.payload as { reason?: unknown };
    if (!isRefusedReason(reason)) return;
    const ended = endsSubscription(reason, subscription);
    if (ended) {
      subscriptions.delete(envelope.channel);
      // The server ignores this for a channel it never subscribed.
      link.transmit(envelope.channel, "unsubscribe", {});
    }
    subscription.handler.refused(reason, ended);
  };
  const deliver = (envelope: Envelope) => {
    const subscription = subscriptions.get(envelope.channel);
    if (subscription === undefined) return;
    if (envelope.type === "refused") refuse(envelope, subscription);
    else if (accept(subscription, envelope)) receive(subscription, envelope);
  };

  link.start();

  return {
    subscribe(handler) {
      if (subscriptions.has(handler.name)) throw new Error(`channel ${handler.name} is subscribed`);
      const subscription = { handler, last_seq: 0, asking: false };
      subscriptions.set(handler.name, subscription);
      ask(handler.name, subscription);
      return () => {
        if (subscriptions.get(handler.name) !== subscription) return;
        subscriptions.delete(handler.name);
        link.transmit(handler.name, "unsubscribe", {});
      };
    },
    send: (channel, type, payload) => link.transmit(channel, type, payload),
    resubscribe(channel) {
      const subscription = subscriptions.get(channel);
      if (subscription !== undefined) ask(channel, subscription);
    },
    close: () => link.close(),
  };
}

/** One socket at a time, reconnecting with backoff until closed. */
function createLink(options: SocketOptions, on: LinkEvents) {
  let socket: SocketLike | null = null;
  let is_open = false;
  let cancel_retry: (() => void) | null = null;
  let attempt = 0;
  let opened_at_ms = 0;
  let stopped = false;

  const connect = () => {
    const next = options.connect();
    socket = next;
    next.onopen = () => {
      is_open = true;
      opened_at_ms = options.now_ms();
      options.onConnection("open");
      on.opened();
    };
    next.onmessage = (event) => {
      const envelope = parseEnvelope(String(event.data));
      if (envelope !== null && !stopped) on.received(envelope);
    };
    next.onclose = () => {
      const was_open = is_open;
      is_open = false;
      if (stopped) return;
      // A server that accepts and closes at once (its rate bound) must still back off.
      if (was_open && options.now_ms() - opened_at_ms >= stable_ms_min) attempt = 0;
      options.onConnection("reconnecting");
      cancel_retry = options.schedule(() => {
        cancel_retry = null;
        options.onRetry();
        connect();
      }, backoffDelay_ms(attempt));
      attempt += 1;
    };
  };

  return {
    start() {
      options.onConnection("connecting");
      connect();
    },
    /** `false` unless the socket is open. */
    transmit(channel: string, type: string, payload: object): boolean {
      if (!is_open || socket === null) return false;
      socket.send(JSON.stringify({ channel, seq: 0, type, payload }));
      return true;
    },
    close() {
      stopped = true;
      is_open = false;
      cancel_retry?.();
      cancel_retry = null;
      socket?.close();
    },
  };
}

function endsSubscription(reason: RefusedReason, subscription: Subscription): boolean {
  // `room_unavailable` also answers a command: then the subscription stands.
  const answers_command = reason === "room_unavailable" && !subscription.asking;
  return refusal_ends_subscription[reason] && !answers_command;
}

/** False for an envelope already seen; else notes its place in the channel's stream. */
function accept(subscription: Subscription, { type, seq }: Envelope): boolean {
  // A `reject` answers one socket at seq 0: it is no part of the channel's stream.
  if (type === "reject") return true;
  const resets = subscription.handler.resets.has(type);
  if (seq <= subscription.last_seq && !resets) return false;
  subscription.last_seq = seq;
  if (resets) subscription.asking = false;
  return true;
}

function receive({ handler }: Subscription, envelope: Envelope) {
  try {
    handler.receive(envelope);
  } catch (error) {
    // One bad payload must not break the socket.
    console.warn(`channel ${envelope.channel}: bad ${envelope.type} message`, error);
  }
}
