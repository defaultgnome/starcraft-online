import { Show } from "solid-js";
import type { RoomStatus } from "../gen/engine";
import { Button } from "../ui/Button";
import { PlayOnPrompt } from "./PlayOnPrompt";
import { resultLine } from "./room-status";

/** Shown once the game has a result: what it is, and the play-on offer after a loss on time. */
export function RoomNotice(props: {
  room: RoomStatus;
  seat: number | null;
  names: [string, string];
  onPlayOn(): void;
  /** The engine has ended the game. */
  over: boolean;
  /** Opens the result screen. */
  onResult(): void;
}) {
  return (
    <Show when={props.room.result}>
      {(result) => (
        <div
          role="status"
          class="panel flex flex-none flex-wrap items-center justify-center gap-3 px-3 py-2 text-sm"
        >
          <span class="t0 font-semibold">{resultLine(result(), props.names)}</span>
          <Show when={props.room.untimed && !props.over}>
            <span class="tl">Playing on with no clock.</span>
          </Show>
          <PlayOnPrompt room={props.room} seat={props.seat} onPlayOn={props.onPlayOn} />
          <Button size="small" color="secondary" onClick={() => props.onResult()}>
            Result
          </Button>
        </div>
      )}
    </Show>
  );
}
