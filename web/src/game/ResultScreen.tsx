// The end of a game: who won and how, and each player's VP. Closing it leaves the table in view.
import { Show } from "solid-js";
import type { MissionCard } from "../gen/data";
import type { GameView, RoomStatus } from "../gen/engine";
import { paths } from "../router";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { PlayOnPrompt } from "./PlayOnPrompt";
import { resultLine } from "./room-status";
import type { Ledger } from "./scoring";
import { ScoringTable } from "./ScoringView";

export function ResultScreen(props: {
  open: boolean;
  room: RoomStatus;
  view: GameView;
  seat: number | null;
  names: [string, string];
  ledger: Ledger;
  mission: MissionCard | undefined;
  onPlayOn(): void;
  onClose(): void;
}) {
  return (
    <Dialog open={props.open} onClose={() => props.onClose()} title="Game result">
      <Show when={props.room.result}>
        {(result) => (
          <p class="t0 text-center text-lg font-semibold">{resultLine(result(), props.names)}</p>
        )}
      </Show>
      <div class="mt-4">
        <ScoringTable
          view={props.view}
          ledger={props.ledger}
          names={props.names}
          mission={props.mission}
        />
      </div>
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
