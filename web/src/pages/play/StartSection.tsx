import { useLocation, useNavigate } from "@solidjs/router";
import { Show } from "solid-js";
import { useStartTable } from "../../data/mutations";
import type { Table } from "../../gen/api";
import { paths } from "../../router";
import { markEntered } from "../../shell/enter-game";
import { Button } from "../../ui/Button";
import { startHint } from "./table-view";

const call_to_action = "!h-14 w-full !text-[17px]";

/** Opens the draft, then starts the game. */
export function StartSection(props: {
  table: Table | null;
  hosting: boolean;
  opening: boolean;
  onOpen: () => void;
}) {
  const navigate = useNavigate();
  const location = useLocation();
  const start = useStartTable();
  const enterGame = async (id: number) => {
    const started = await start.mutate({ id, body: undefined }).catch(() => null);
    if (!started) return;
    // The shell enters the game too when `table_started` arrives first: whoever is second stays.
    markEntered(started.game_id);
    const game = paths.game(started.game_id);
    if (location.pathname !== game()) navigate(game);
  };
  return (
    <div class="mt-2 flex flex-col items-center gap-3.5">
      <Show
        when={props.table}
        fallback={
          <>
            <Button
              variant="cta"
              color="secondary"
              class={call_to_action}
              disabled={props.opening}
              onClick={props.onOpen}
            >
              {props.opening ? "Opening…" : "Open table"}
            </Button>
            <span class="tl text-[13px]">Opening lists your table in the lobby</span>
          </>
        }
      >
        {(table) => (
          <>
            <Button
              variant="cta"
              color="secondary"
              class={call_to_action}
              disabled={!props.hosting || table().status !== "ready" || start.isPending}
              onClick={() => enterGame(table().id)}
            >
              {start.isPending ? "Starting…" : "Start"}
            </Button>
            <span class="tl text-center text-[13px]">{startHint(table(), props.hosting)}</span>
          </>
        )}
      </Show>
    </div>
  );
}
