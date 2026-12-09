// The play-on offer after a loss on time, on the notice line and on the result screen.
import { Show } from "solid-js";
import type { RoomStatus } from "../gen/engine";
import { Button } from "../ui/Button";
import { type PlayOnOffer, playOnOffer } from "./room-status";

const offer_lines: Record<PlayOnOffer, string> = {
  offer: "You can play on with no clock. The result stays.",
  opponent_waits: "Your opponent wants to play on with no clock. The result stays.",
  waiting: "Waiting for your opponent to agree to play on.",
};

export function PlayOnPrompt(props: { room: RoomStatus; seat: number | null; onPlayOn(): void }) {
  const offer = () => playOnOffer(props.room, props.seat);
  return (
    <>
      <Show when={offer()}>{(kind) => <span class="tl">{offer_lines[kind()]}</span>}</Show>
      <Show when={offer() !== null && offer() !== "waiting"}>
        <Button size="small" onClick={() => props.onPlayOn()}>
          Play on
        </Button>
      </Show>
    </>
  );
}
