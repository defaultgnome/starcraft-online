import { type QueryClient, useQueryClient } from "@tanstack/solid-query";
import { createEffect, createMemo, createSignal } from "solid-js";
import type { LobbyEnvelope, TableStarted } from "../gen/api";
import { keys } from "./keys";
import { backoffDelay_ms, parseLobbyMessage, staleKeys } from "./lobby-protocol";
import { useSession } from "./session";

export type Connection = "connecting" | "open" | "reconnecting";

const mock = import.meta.env.VITE_API === "mock";
const [connection, setConnection] = createSignal<Connection>(mock ? "open" : "connecting");
const [online_count, setOnlineCount] = createSignal<number | null>(null);

export { connection, online_count };

/** Call once, in the app shell: holds the lobby socket open while signed in. */
export function useLobbySocket(onTableStarted: (started: TableStarted) => void): void {
  const session = useSession();
  const client = useQueryClient();
  const user_id = createMemo(() => session.user()?.id ?? null);
  createEffect(
    () => user_id(),
    (id) => {
      if (id === null || mock) return;
      return openLobby(client, onTableStarted);
    },
  );
}

/** Connects, resubscribes after every drop; returns the way to stop. */
function openLobby(
  client: QueryClient,
  onTableStarted: (started: TableStarted) => void,
): () => void {
  let socket: WebSocket;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let attempt = 0;
  let stopped = false;

  const receive = (message: LobbyEnvelope) => {
    if (message.type === "snapshot") setOnlineCount(message.payload.online_count);
    if (message.type === "online") setOnlineCount(message.payload.count);
    if (message.type === "table_started") onTableStarted(message.payload);
    for (const queryKey of staleKeys(message)) client.invalidateQueries({ queryKey });
  };
  const connect = () => {
    const scheme = location.protocol === "https:" ? "wss:" : "ws:";
    socket = new WebSocket(`${scheme}//${location.host}/ws`);
    socket.onopen = () => {
      attempt = 0;
      setConnection("open");
      const subscribe = { channel: "lobby", seq: 0, type: "subscribe", payload: { last_seq: 0 } };
      socket.send(JSON.stringify(subscribe));
    };
    socket.onmessage = (event) => {
      const message = parseLobbyMessage(String(event.data));
      if (message) receive(message);
    };
    socket.onclose = () => {
      if (stopped) return;
      setConnection("reconnecting");
      timer = setTimeout(() => {
        // The server drops the sockets of ended sessions: ask whether we are still signed in.
        // Late on purpose, so that our own Sign out has been answered by now.
        client.invalidateQueries({ queryKey: keys.me });
        connect();
      }, backoffDelay_ms(attempt));
      attempt += 1;
    };
  };

  setConnection("connecting");
  connect();
  return () => {
    stopped = true;
    clearTimeout(timer);
    socket.close();
    setConnection("connecting");
    setOnlineCount(null);
  };
}
