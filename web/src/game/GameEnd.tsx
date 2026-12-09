// The end of the game on the live screen: saving, conceding, the result line and the result
// screen.
import { Show } from "solid-js";
import type { HeldView } from "../data/game-channel";
import type { GameInfo } from "../gen/api";
import type { MissionCard } from "../gen/data";
import type { ClientMessageSave, Command } from "../gen/engine";
import { toast } from "../ui/toast";
import { ConcedeButton } from "./ConcedeButton";
import { ResultScreen } from "./ResultScreen";
import type { Ledger } from "./scoring";
import { RoomNotice } from "./RoomNotice";
import { canConcede, takesCommands } from "./room-status";
import { SaveButton, SaveNotice } from "./SaveGame";
import { useResultScreen } from "./use-result-screen";

export function GameActions(props: {
  held: HeldView;
  info: GameInfo;
  send(command: Command): number | null;
  onSave(ask: ClientMessageSave): void;
}) {
  return (
    <>
      <SaveButton {...props} />
      <ConcedeAction {...props} />
    </>
  );
}

function ConcedeAction(props: {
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
      <ConcedeButton recorded={props.held.room.result !== null} onConcede={concede} />
    </Show>
  );
}

export function EndNotice(props: {
  held: HeldView;
  info: GameInfo;
  names: [string, string];
  ledger: Ledger;
  mission: MissionCard | undefined;
  onPlayOn(): void;
  onSave(ask: ClientMessageSave): void;
}) {
  const result_screen = useResultScreen(
    () => props.held.room,
    () => props.held.view.result !== null,
  );
  return (
    <Show when={props.held.room.result} fallback={<SaveNotice {...props} />}>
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
        ledger={props.ledger}
        mission={props.mission}
        onPlayOn={props.onPlayOn}
        onClose={result_screen.close}
      />
    </Show>
  );
}
