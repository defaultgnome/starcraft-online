import { createEffect, createSignal } from "solid-js";
import type { Command } from "../gen/engine";
import type { ChannelHandler } from "./socket";
import { tabSocket } from "./ws";

export type GameFeed = "subscribing" | "live" | "unavailable";

export interface GameSink {
  status(feed: GameFeed): void;
}

/** One game's channel. Payloads are ignored until the game pillar reads them. */
export function gameChannel(game_id: number, sink: GameSink): ChannelHandler {
  return {
    name: `game:${game_id}`,
    resets: new Set(["view"]),
    receive: () => sink.status("live"),
    refused(reason) {
      // `no_commands` refuses one command, not the feed.
      if (reason !== "no_commands") sink.status("unavailable");
    },
  };
}

/** In a page: follows one game while `game_id` is set; unsubscribes when it changes or leaves. */
export function useGameChannel(game_id: () => number | null) {
  const [feed, setFeed] = createSignal<GameFeed>("subscribing");
  let client_id = 0;
  createEffect(
    () => [tabSocket(), game_id()] as const,
    ([socket, id]) => {
      if (socket === null || id === null) return;
      setFeed("subscribing");
      const off = socket.subscribe(gameChannel(id, { status: setFeed }));
      return off;
    },
  );
  /** `false` unless the socket is open. */
  const send = (command: Command): boolean => {
    const socket = tabSocket();
    const id = game_id();
    if (socket === null || id === null) return false;
    client_id += 1;
    return socket.send(`game:${id}`, "command", { client_id, command });
  };
  return { feed, send };
}
