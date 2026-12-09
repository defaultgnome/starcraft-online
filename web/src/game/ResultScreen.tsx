// The end of a game: who won and how, and each player's VP. Closing it leaves the table in view.
import { For, Show } from "solid-js";
import type { GameView, RoomStatus } from "../gen/engine";
import { paths } from "../router";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { PlayOnPrompt } from "./PlayOnPrompt";
import { resultLine } from "./room-status";

export function ResultScreen(props: {
  open: boolean;
  room: RoomStatus;
  view: GameView;
  seat: number | null;
  names: [string, string];
  onPlayOn(): void;
  onClose(): void;
}) {
  const vp = (seat: 0 | 1) => props.view.players[seat]?.victory_points ?? "—";
  return (
    <Dialog open={props.open} onClose={() => props.onClose()} title="Game result">
      <Show when={props.room.result}>
        {(result) => (
          <p class="t0 text-center text-lg font-semibold">{resultLine(result(), props.names)}</p>
        )}
      </Show>
      <dl class="mt-4 grid grid-cols-2 gap-3 text-center">
        <For each={[0, 1] as const}>
          {(seat) => (
            <div class="fr flex min-w-0 flex-col gap-1 px-3 py-3">
              <dt class="tl truncate text-sm">{props.names[seat]}</dt>
              <dd class="num t0 text-2xl">{vp(seat)} VP</dd>
            </div>
          )}
        </For>
      </dl>
      <div class="mt-4 flex flex-col items-center gap-2 text-center text-sm empty:hidden">
        <PlayOnPrompt room={props.room} seat={props.seat} onPlayOn={props.onPlayOn} />
      </div>
      <div class="mt-5 flex flex-wrap justify-end gap-2">
        <Button size="small" color="secondary" onClick={() => props.onClose()}>
          View table
        </Button>
        <Button size="small" href={paths.play()}>
          Back to Play
        </Button>
      </div>
    </Dialog>
  );
}
