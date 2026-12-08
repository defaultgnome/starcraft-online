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
  /** Message types that carry the whole state: they reset `last_seq` (the server may have restarted). */
  resets: ReadonlySet<string>;
  receive(envelope: Envelope): void;
  refused(reason: RefusedReason): void;
}

export interface SocketOptions {
  connect: () => SocketLike;
  /** Runs `run` after `delay_ms`; returns the way to cancel. */
  schedule: (run: () => void, delay_ms: number) => () => void;
  onConnection: (connection: Connection) => void;
  /** Before each reconnect (the server drops the sockets of ended sessions: ask who we are). */
  onRetry: () => void;
}

export interface Socket {
  /** Returns the way to unsubscribe. One handler per channel per tab: a second one throws. */
  subscribe(handler: ChannelHandler): () => void;
  /** `false` unless the socket is open. */
  send(channel: string, type: "command", payload: object): boolean;
  /** Stops for good: no reconnect. Subscriptions stay as they were. */
  close(): void;
}

const reconnect_delay_first_ms = 1000;
/** Soft limit: a long outage retries at this pace. */
const reconnect_delay_ms_max = 30_000;

export function backoffDelay_ms(attempt: number): number {
  return Math.min(reconnect_delay_first_ms * 2 ** attempt, reconnect_delay_ms_max);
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
  if (typeof seq !== "number" || !Number.isInteger(seq)) return null;
  if (typeof payload !== "object" || payload === null) return null;
  return { channel, seq, type, payload };
}

interface Subscription {
  handler: ChannelHandler;
  last_seq: number;
}

export function createSocket(options: SocketOptions): Socket {
  const subscriptions = new Map<string, Subscription>();
  let socket: SocketLike | null = null;
  let is_open = false;
  let cancel_retry: (() => void) | null = null;
  let attempt = 0;
  let stopped = false;

  const transmit = (channel: string, type: string, payload: object): boolean => {
    if (!is_open || socket === null) return false;
    socket.send(JSON.stringify({ channel, seq: 0, type, payload }));
    return true;
  };
  const resubscribe = (name: string, subscription: Subscription) =>
    transmit(name, "subscribe", { last_seq: subscription.last_seq });

  const refuse = (envelope: Envelope, subscription: Subscription) => {
    const reason = (envelope.payload as { reason?: RefusedReason }).reason;
    if (reason === undefined) return;
    // The server did not subscribe it: do not resend it after a reconnect.
    if (reason === "unknown_channel" || reason === "too_many_subscriptions") {
      subscriptions.delete(envelope.channel);
    }
    subscription.handler.refused(reason);
  };
  const deliver = (envelope: Envelope) => {
    const subscription = subscriptions.get(envelope.channel);
    if (subscription === undefined) return;
    if (envelope.type === "refused") {
      refuse(envelope, subscription);
      return;
    }
    if (subscription.handler.resets.has(envelope.type)) {
      subscription.last_seq = envelope.seq;
    } else if (envelope.seq <= subscription.last_seq) {
      return;
    } else {
      subscription.last_seq = envelope.seq;
    }
    subscription.handler.receive(envelope);
  };

  const connect = () => {
    const next = options.connect();
    socket = next;
    next.onopen = () => {
      is_open = true;
      options.onConnection("open");
      for (const [name, subscription] of subscriptions) resubscribe(name, subscription);
    };
    next.onmessage = (event) => {
      // A server that accepts and closes at once must still back off: only a message resets.
      attempt = 0;
      const envelope = parseEnvelope(String(event.data));
      if (envelope !== null) deliver(envelope);
    };
    next.onclose = () => {
      is_open = false;
      if (stopped) return;
      options.onConnection("reconnecting");
      cancel_retry = options.schedule(() => {
        cancel_retry = null;
        options.onRetry();
        connect();
      }, backoffDelay_ms(attempt));
      attempt += 1;
    };
  };

  options.onConnection("connecting");
  connect();

  return {
    subscribe(handler) {
      if (subscriptions.has(handler.name)) throw new Error(`channel ${handler.name} is subscribed`);
      const subscription = { handler, last_seq: 0 };
      subscriptions.set(handler.name, subscription);
      resubscribe(handler.name, subscription);
      return () => {
        if (subscriptions.get(handler.name) !== subscription) return;
        subscriptions.delete(handler.name);
        transmit(handler.name, "unsubscribe", {});
      };
    },
    send: (channel, type, payload) => transmit(channel, type, payload),
    close() {
      stopped = true;
      is_open = false;
      cancel_retry?.();
      cancel_retry = null;
      socket?.close();
    },
  };
}
