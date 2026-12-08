import { useQueryClient } from "@tanstack/solid-query";
import { createEffect, createMemo, createSignal } from "solid-js";
import { keys } from "./keys";
import { useSession } from "./session";
import { type Connection, createSocket, type Socket } from "./socket";

const [connection, setConnection] = createSignal<Connection>("connecting");
const [tabSocket, setTabSocket] = createSignal<Socket | null>(null);

/** `tabSocket`: this tab's one socket while signed in; channels subscribe through it. */
export { connection, tabSocket };

/** Call once, in the app shell: holds the tab's socket open while signed in. */
export function useTabSocket(): void {
  const session = useSession();
  const client = useQueryClient();
  const user_id = createMemo(() => session.user()?.id ?? null);
  // A new user gets a fresh socket and fresh `last_seq`s.
  createEffect(
    () => user_id(),
    (id) => {
      if (id === null) return;
      const socket = createSocket({
        connect: () => {
          const scheme = location.protocol === "https:" ? "wss:" : "ws:";
          return new WebSocket(`${scheme}//${location.host}/ws`);
        },
        schedule: (run, delay_ms) => {
          const timer = setTimeout(run, delay_ms);
          return () => clearTimeout(timer);
        },
        now_ms: () => Date.now(),
        onConnection: setConnection,
        // Late on purpose, so that our own Sign out has been answered by now.
        onRetry: () => client.invalidateQueries({ queryKey: keys.me }),
      });
      setTabSocket(socket);
      return () => {
        socket.close();
        setTabSocket(null);
        setConnection("connecting");
      };
    },
  );
}
