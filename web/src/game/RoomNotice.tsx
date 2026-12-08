import { Show } from "solid-js";
import type { RoomStatus } from "../gen/engine";
import { Button } from "../ui/Button";
import { type PlayOnOffer, playOnOffer, resultLine } from "./room-status";

const offer_lines: Record<PlayOnOffer, string> = {
  offer: "You can play on with no clock. The result stays.",
  opponent_waits: "Your opponent wants to play on with no clock. The result stays.",
  waiting: "Waiting for your opponent to agree to play on.",
};

/** Shown once the game has a result: what it is, and the play-on offer after a loss on time. */
export function RoomNotice(props: {
  room: RoomStatus;
  seat: number | null;
  names: [string, string];
  onPlayOn(): void;
}) {
  const offer = () => playOnOffer(props.room, props.seat);
  return (
    <Show when={props.room.result}>
      {(result) => (
        <div
          role="status"
          class="panel flex flex-none flex-wrap items-center justify-center gap-3 px-3 py-2 text-sm"
        >
          <span class="t0 font-semibold">{resultLine(result(), props.names)}</span>
          <Show when={props.room.untimed}>
            <span class="tl">Playing on with no clock.</span>
          </Show>
          <Show when={offer()}>{(kind) => <span class="tl">{offer_lines[kind()]}</span>}</Show>
          <Show when={offer() !== null && offer() !== "waiting"}>
            <Button size="small" onClick={() => props.onPlayOn()}>
              Play on
            </Button>
          </Show>
        </div>
      )}
    </Show>
  );
}
