// Saving a game: the button beside Concede, and the line that says what became of it.
import { createSignal, Show } from "solid-js";
import type { HeldView } from "../data/game-channel";
import type { GameInfo } from "../gen/api";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { ResumeButton } from "../ui/ResumeButton";
import { type SaveOffer, saveOffer } from "./room-status";

const buttons: Record<SaveOffer, string> = {
  save: "Save game",
  propose: "Propose save",
  waiting: "Save proposed",
  opponent_waits: "Agree to save",
};

interface Props {
  held: HeldView;
  info: GameInfo;
  onSave(): void;
}

const offerOf = (props: Props): SaveOffer | null =>
  saveOffer(props.held.room, props.held.view.result !== null, props.info.seat, props.info.ranked);

/** Asked twice: a saved game is not continued, only resumed as a new unranked one. */
export function SaveButton(props: Props) {
  const [asking, setAsking] = createSignal(false);
  const save = () => {
    setAsking(false);
    props.onSave();
  };
  return (
    <Show when={offerOf(props)}>
      {(offer) => (
        <>
          <Button
            size="small"
            color="secondary"
            disabled={offer() === "waiting"}
            onClick={() => setAsking(true)}
          >
            {buttons[offer()]}
          </Button>
          <Dialog open={asking()} onClose={() => setAsking(false)} title="Save the game?">
            <p>
              {props.info.ranked
                ? "If you both agree, this ranked game ends with no result."
                : "The game stops here for both players."}{" "}
              Either player can later resume it as a new unranked game.
            </p>
            <div class="mt-5 flex flex-wrap justify-end gap-2">
              {/* First in focus: Enter on a fresh pop-up must not save. */}
              <Button size="small" color="secondary" autofocus onClick={() => setAsking(false)}>
                Keep playing
              </Button>
              <Button size="small" onClick={save}>
                {buttons[offer()]}
              </Button>
            </div>
          </Dialog>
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
