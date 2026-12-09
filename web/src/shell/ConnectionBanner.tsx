import { Match, Switch } from "solid-js";
import { lobby_dead } from "../data/lobby-channel";
import { connection } from "../data/ws";

const BANNER = "st-eq bg-bg1 border-eq border-b py-1 text-center text-xs";

export function ConnectionBanner() {
  return (
    <Switch>
      <Match when={connection() === "reconnecting"}>
        <p role="status" class={BANNER}>
          Connection lost. Reconnecting…
        </p>
      </Match>
      <Match when={lobby_dead()}>
        <p role="status" class={BANNER}>
          Live lobby updates stopped.{" "}
          <button type="button" class="underline" onClick={() => window.location.reload()}>
            Reload
          </button>
        </p>
      </Match>
    </Switch>
  );
}
