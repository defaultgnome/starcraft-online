import { Show } from "solid-js";
import { connection } from "../data/ws";

export function ConnectionBanner() {
  return (
    <Show when={connection() === "reconnecting"}>
      <p role="status" class="st-eq bg-bg1 border-eq border-b py-1 text-center text-xs">
        Connection lost. Reconnecting…
      </p>
    </Show>
  );
}
