import { Show } from "solid-js";
import type { RoomStatus } from "../gen/engine";
import { Button } from "../ui/Button";
import { resultLine } from "./room-status";

/** Shown once the game has a result. */
export function RoomNotice(props: {
  room: RoomStatus;
  names: [string, string];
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
          <Button size="small" color="secondary" onClick={() => props.onResult()}>
            Result
          </Button>
        </div>
      )}
    </Show>
  );
}
