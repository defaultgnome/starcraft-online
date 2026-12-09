import { useQueryClient } from "@tanstack/solid-query";
import { createEffect, createSignal } from "solid-js";
import type { TableStarted } from "../gen/api";
import { lobbyMessageOf, staleKeys } from "./lobby-protocol";
import type { ChannelHandler } from "./socket";
import { tabSocket } from "./ws";

const [online_count, setOnlineCount] = createSignal<number | null>(null);
const [started, setStarted] = createSignal<TableStarted | null>(null);

/** `started`: the latest table start the server told this tab about. */
export { online_count, started };

const [lobby_dead, setLobbyDead] = createSignal(false);

/** The server refused the lobby: nothing in it updates until the page is loaded again. */
export { lobby_dead };

export interface LobbySink {
  invalidate(key: readonly unknown[]): void;
  setOnline(count: number | null): void;
  started(started: TableStarted): void;
  dead(): void;
}

/** The lobby channel's messages, as effects on the sink. */
export function lobbyChannel(sink: LobbySink): ChannelHandler {
  return {
    name: "lobby",
    resets: new Set(["snapshot"]),
    receive(envelope) {
      const message = lobbyMessageOf(envelope);
      if (message === null) return;
      if (message.type === "snapshot") {
        sink.setOnline(message.payload.online_count);
        if (message.payload.started !== null) sink.started(message.payload.started);
      }
      if (message.type === "online") sink.setOnline(message.payload.count);
      if (message.type === "table_started") sink.started(message.payload);
      // After `started`, so that navigation beats the refetch that empties the table.
      for (const key of staleKeys(message)) sink.invalidate(key);
    },
    refused(reason) {
      // The lobby is always open to its subscriber: a refusal is a server bug.
      console.warn(`lobby channel refused: ${reason}`);
      // `no_commands` refuses one command, not the feed.
      if (reason !== "no_commands") sink.dead();
    },
  };
}

/** Call once, in the app shell: subscribes the lobby on the tab's socket. */
export function useLobbyChannel(): void {
  const client = useQueryClient();
  createEffect(
    () => tabSocket(),
    (socket) => {
      if (socket === null) return;
      const off = socket.subscribe(
        lobbyChannel({
          invalidate: (queryKey) => client.invalidateQueries({ queryKey }),
          setOnline: setOnlineCount,
          started: setStarted,
          dead: () => setLobbyDead(true),
        }),
      );
      return () => {
        off();
        setOnlineCount(null);
        setStarted(null);
        setLobbyDead(false);
      };
    },
  );
}
