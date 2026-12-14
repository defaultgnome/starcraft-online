// The end of the game on the live screen: conceding, the result line and the result screen.
import { Show } from "solid-js";
import type { HeldView } from "../data/game-channel";
import type { GameInfo } from "../gen/api";
import type { MissionCard } from "../gen/data";
import type { Command } from "../gen/engine";
import { toast } from "../ui/toast";
import { ConcedeButton } from "./ConcedeButton";
import { ResultScreen } from "./ResultScreen";
import { RoomNotice } from "./RoomNotice";
import { canConcede } from "./room-status";
import { useResultScreen } from "./use-result-screen";

export function GameActions(props: {
  held: HeldView;
  info: GameInfo;
  send(command: Command): number | null;
}) {
  const concede = () => {
    if (props.send({ concede: {} }) === null) {
      toast("Not connected. Try again in a moment.", "error");
    }
  };
  return (
    <Show when={canConcede(props.held.room, props.held.view.result !== null, props.info.seat)}>
      <ConcedeButton onConcede={concede} />
    </Show>
  );
}

export function EndNotice(props: {
  held: HeldView;
  info: GameInfo;
  names: [string, string];
  mission: MissionCard | undefined;
}) {
  const result_screen = useResultScreen(() => props.held.room);
  return (
    <Show when={props.held.room.result} fallback={<NoResult closed={props.held.room.closed} />}>
      <RoomNotice room={props.held.room} names={props.names} onResult={result_screen.show} />
      <ResultScreen
        open={result_screen.open()}
        room={props.held.room}
        view={props.held.view}
        seat={props.info.seat}
        names={props.names}
        mission={props.mission}
        onClose={result_screen.close}
      />
    </Show>
  );
}

/** A game closed with no result: one saved before saving was removed. */
function NoResult(props: { closed: boolean }) {
  return (
    <Show when={props.closed}>
      <p role="status" class="panel m-0 flex-none px-3 py-2 text-center text-sm">
        This game ended with no result.
      </p>
    </Show>
  );
}
