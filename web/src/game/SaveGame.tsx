// Saving a game: the menu entry above Concede, and the line that says what became of it.
import { Portal } from "@solidjs/web";
import { createSignal, Show } from "solid-js";
import type { HeldView } from "../data/game-channel";
import type { GameInfo } from "../gen/api";
import type { ClientMessageSave } from "../gen/engine";
import { ConfirmDialog } from "../ui/ConfirmDialog";
import { ResumeButton } from "../ui/ResumeButton";
import { MenuButton } from "./GameMenu";
import { type SaveOffer, saveAsk, saveOffer } from "./room-status";

const buttons: Record<SaveOffer, string> = {
  save: "Save game",
  propose: "Propose save",
  waiting: "Withdraw save",
  opponent_waits: "Agree to save",
};

interface Props {
  held: HeldView;
  info: GameInfo;
  onSave(ask: ClientMessageSave): void;
}

const offerOf = (props: Props): SaveOffer | null =>
  saveOffer(props.held.room, props.held.view.result !== null, props.info.seat, props.info.ranked);

/**
 * Saving is asked twice: a saved game is not continued, only resumed as a new unranked one.
 * Withdrawing a proposal is not.
 */
export function SaveButton(props: Props) {
  // What the open pop-up will send, fixed when it opened: an offer withdrawn meanwhile is
  // refused by the server, not turned into a proposal.
  const [asking, setAsking] = createSignal<ClientMessageSave | null>(null);
  const press = (offer: SaveOffer) => {
    const ask = saveAsk(props.held.room, offer);
    if (ask.action === "withdraw") props.onSave(ask);
    else setAsking(ask);
  };
  const save = () => {
    const ask = asking();
    setAsking(null);
    if (ask) props.onSave(ask);
  };
  const confirm = () => buttons[asking()?.action === "accept" ? "opponent_waits" : "propose"];
  return (
    <Show when={offerOf(props)}>
      {(offer) => (
        <>
          <MenuButton label={buttons[offer()]} onClick={() => press(offer())} />
          <Portal>
            <ConfirmDialog
              open={asking() !== null}
              title="Save the game?"
              body={`${
                props.info.ranked
                  ? "If you both agree, this ranked game ends with no result."
                  : "The game stops here for both players."
              } Either player can later resume it as a new unranked game.`}
              action={props.info.ranked ? confirm() : buttons.save}
              color="primary"
              cancel="Keep playing"
              onCancel={() => setAsking(null)}
              onConfirm={save}
            />
          </Portal>
        </>
      )}
    </Show>
  );
}

/** Shown for a saved game, and while a ranked game's save waits for one player. */
export function SaveNotice(props: Props) {
  const line = () => {
    if (props.held.room.saved) return "The game is saved, with no result.";
    const offer = offerOf(props);
    if (offer === "opponent_waits") {
      return "Your opponent wants to save the game. It would end with no result.";
    }
    return offer === "waiting" ? "Waiting for your opponent to agree to save." : null;
  };
  return (
    <Show when={line()}>
      {(text) => (
        <div
          role="status"
          class="panel flex flex-none flex-wrap items-center justify-center gap-3 px-3 py-2 text-sm"
        >
          <span class="t0 font-semibold">{text()}</span>
          <Show when={props.held.room.saved && props.info.seat !== null}>
            <ResumeButton game_id={props.info.game_id} />
          </Show>
        </div>
      )}
    </Show>
  );
}
