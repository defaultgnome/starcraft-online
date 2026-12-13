// The `game:<id>` channel (ARCHITECTURE §8): one view per subscribe, then events applied to it
// by the same engine the server runs, checked against the server's hash (ADR-0006).
import { createEffect, createSignal } from "solid-js";
import type { Engine, EngineResult } from "../engine/engine";
import type {
  ClientMessageSave,
  Command,
  Event,
  GameView,
  RoomStatus,
  ServerEnvelope,
  ServerMessageEvents,
  ServerMessageRejectReason,
} from "../gen/engine";
import type { ChannelHandler } from "./socket";
import { tabSocket } from "./ws";

/** `out_of_step`: the view could not be kept equal to the server's, and the feed is given up. */
export type GameFeed = "subscribing" | "live" | "unavailable" | "out_of_step";

/**
 * Soft limit: a client whose engine disagrees with the server's would otherwise ask for the view
 * after every command. An applied update starts the count over.
 */
export const resyncs_in_a_row_max = 3;

export interface HeldView {
  view: GameView;
  room: RoomStatus;
  /** When `room` arrived: its clock counts down from then. */
  received_at_ms: number;
}

export interface GameChannelOptions {
  engine: Pick<Engine, "applyEvents">;
  now_ms: () => number;
  status(feed: GameFeed): void;
  held(held: HeldView): void;
  /** What happened, for the animation; `ack` is set when this tab's user sent the command. */
  events(events: Event[], ack: number | null): void;
  rejected(client_id: number, reason: ServerMessageRejectReason): void;
  /** The held view is no longer the server's: subscribe again for a new one. */
  resync(): void;
  /** Unsubscribe: nothing more of this channel is wanted. */
  abandon(): void;
}

/** One game's channel. */
export function gameChannel(game_id: number, options: GameChannelOptions): ChannelHandler {
  // `null` until a view arrives, and again while a lost one is being asked for.
  let held: { view: GameView; seq: number } | null = null;
  const publish = (view: GameView, seq: number, room: RoomStatus) => {
    held = { view, seq };
    options.held({ view, room, received_at_ms: options.now_ms() });
  };
  let resyncs_in_a_row = 0;
  let given_up = false;
  const lose = (why: string) => {
    held = null;
    if (resyncs_in_a_row === resyncs_in_a_row_max) {
      console.warn(`game ${game_id}: ${why}; giving the feed up`);
      given_up = true;
      options.status("out_of_step");
      options.abandon();
      return;
    }
    resyncs_in_a_row += 1;
    console.warn(`game ${game_id}: ${why}; asking for the view again`);
    options.resync();
  };
  return {
    name: `game:${game_id}`,
    resets: new Set(["view"]),
    receive(envelope) {
      if (given_up) return;
      // Trusted beyond its envelope: both sides are built from the same Zig structs.
      const message = envelope as ServerEnvelope;
      if (message.type === "reject") {
        options.rejected(message.payload.client_id, message.payload.reason);
      } else if (message.type === "view") {
        publish(message.payload.view, message.seq, message.payload.room);
        options.status("live");
      } else if (message.type === "events" || message.type === "room") {
        if (held === null) return;
        if (message.seq !== held.seq + 1) return lose(`seq ${message.seq} after ${held.seq}`);
        if (message.type === "room") return publish(held.view, message.seq, message.payload.room);
        const next = applied(options.engine, held.view, message.payload);
        if ("failure" in next) return lose(next.failure);
        resyncs_in_a_row = 0;
        publish(next.ok, message.seq, message.payload.room);
        options.events(message.payload.events, message.payload.ack);
      }
    },
    refused(reason, ended) {
      // Still subscribed: the room refused a command, not the feed.
      if (ended) options.status("unavailable");
      else if (reason === "room_unavailable") options.rejected(0, { room: "unavailable" });
    },
  };
}

export interface GameChannelListeners {
  onEvents?(events: Event[], ack: number | null): void;
  onReject?(client_id: number, reason: ServerMessageRejectReason): void;
}

/**
 * In a page: follows one game while `game_id` and `engine` are set; unsubscribes when they
 * change or the page leaves.
 */
export function useGameChannel(
  game_id: () => number | null,
  engine: () => Engine | null,
  listeners: GameChannelListeners = {},
) {
  const [feed, setFeed] = createSignal<GameFeed>("subscribing");
  const [held, setHeld] = createSignal<HeldView | null>(null);
  const [attempt, setAttempt] = createSignal(0);
  let client_id = 0;
  createEffect(
    () => [tabSocket(), game_id(), engine(), attempt()] as const,
    ([socket, id, rules]) => {
      setFeed("subscribing");
      setHeld(null);
      if (socket === null || id === null || rules === null) return;
      const leave: () => void = socket.subscribe(
        gameChannel(id, {
          engine: rules,
          now_ms: () => Date.now(),
          status: setFeed,
          held: setHeld,
          events: (events, ack) => listeners.onEvents?.(events, ack),
          rejected: (sent, reason) => listeners.onReject?.(sent, reason),
          resync: () => socket.resubscribe(`game:${id}`),
          abandon: () => leave(),
        }),
      );
      return leave;
    },
  );
  const transmit = (
    type: "command" | "play_on" | "save" | "review_ok",
    payload: object,
  ): boolean => {
    const socket = tabSocket();
    const id = game_id();
    if (socket === null || id === null) return false;
    return socket.send(`game:${id}`, type, payload);
  };
  return {
    feed,
    /** The game as the server last said; `null` until the first view. */
    held,
    /** The command's `client_id`, or `null` when the socket is not open and nothing went. */
    send(command: Command): number | null {
      client_id += 1;
      return transmit("command", { client_id, command }) ? client_id : null;
    },
    /** Agrees to play on untimed after a loss on time. `false` when nothing went. */
    playOn: (): boolean => transmit("play_on", {}),
    /** Saves, or proposes, accepts or withdraws a save. `false` when nothing went. */
    save: (ask: ClientMessageSave): boolean => transmit("save", ask),
    /** This seat has seen the scoring between Rounds. `false` when nothing went. */
    reviewOk: (): boolean => transmit("review_ok", {}),
    /** Subscribes again after `unavailable`. */
    retry: () => void setAttempt((count) => count + 1),
  };
}

function replayed(
  engine: GameChannelOptions["engine"],
  view: GameView,
  message: ServerMessageEvents,
): EngineResult<GameView> {
  const result = engine.applyEvents(view, message.events);
  if ("failure" in result) return result;
  const { view: next, hash } = result.ok;
  if (hash !== message.hash) return { failure: "the view's hash differs" };
  // The server reads these off its Resolution stack; neither `apply` nor the hash has them.
  const { effect_options, choice_options } = message;
  return { ok: { ...next, effect_options, choice_options } };
}

/** `replayed`, with a throw (a wasm trap) as one more failure. */
function applied(...asked: Parameters<typeof replayed>): EngineResult<GameView> {
  try {
    return replayed(...asked);
  } catch (error) {
    return { failure: `the engine threw: ${String(error)}` };
  }
}
