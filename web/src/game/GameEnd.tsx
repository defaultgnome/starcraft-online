// The end of the game on the live screen: conceding, the result line and the result screen.
import { Show } from "solid-js";
import type { HeldView } from "../data/game-channel";
import type { GameInfo } from "../gen/api";
import type { Command } from "../gen/engine";
import { toast } from "../ui/toast";
import { ConcedeButton } from "./ConcedeButton";
import { ResultScreen } from "./ResultScreen";
import { RoomNotice } from "./RoomNotice";
import { canConcede, takesCommands } from "./room-status";
import { useResultScreen } from "./use-result-screen";

export function ConcedeAction(props: {
  held: HeldView;
  seat: GameInfo["seat"];
  send(command: Command): number | null;
}) {
  const concede = () => {
    if (props.send({ concede: {} }) === null) {
      toast("Not connected. Try again in a moment.", "error");
    }
  };
  return (
    <Show when={canConcede(props.held.room, props.held.view.result !== null, props.seat)}>
      <ConcedeButton recorded={props.held.room.result !== null} onConcede={concede} />
    </Show>
  );
}

export function EndNotice(props: {
  held: HeldView;
  info: GameInfo;
  names: [string, string];
  onPlayOn(): void;
}) {
  const result_screen = useResultScreen(
    () => props.held.room,
    () => props.held.view.result !== null,
  );
  return (
    <Show when={props.held.room.result}>
      <RoomNotice
        room={props.held.room}
        seat={props.info.seat}
        names={props.names}
        onPlayOn={props.onPlayOn}
        onResult={result_screen.show}
        over={!takesCommands(props.held.room, props.held.view.result !== null)}
      />
      <ResultScreen
        open={result_screen.open()}
        room={props.held.room}
        view={props.held.view}
        seat={props.info.seat}
        names={props.names}
        onPlayOn={props.onPlayOn}
        onClose={result_screen.close}
      />
    </Show>
  );
}
