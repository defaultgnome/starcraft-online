// Concede, asked twice: it cannot be taken back.
import { createSignal } from "solid-js";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";

export function ConcedeButton(props: {
  /** The game has its result already (play-on): conceding only ends it. */
  recorded: boolean;
  onConcede(): void;
}) {
  const [asking, setAsking] = createSignal(false);
  const concede = () => {
    setAsking(false);
    props.onConcede();
  };
  return (
    <>
      <Button size="small" color="danger" class="!min-w-0 !px-4" onClick={() => setAsking(true)}>
        Concede
      </Button>
      <Dialog open={asking()} onClose={() => setAsking(false)} title="Concede the game?">
        <p>
          {props.recorded
            ? "The game ends. The recorded result stays."
            : "Your opponent wins. This cannot be undone."}
        </p>
        <div class="mt-5 flex flex-wrap justify-end gap-2">
          {/* First in focus: Enter on a fresh pop-up must not concede. */}
          <Button size="small" color="secondary" autofocus onClick={() => setAsking(false)}>
            Keep playing
          </Button>
          <Button size="small" color="danger" onClick={concede}>
            Concede
          </Button>
        </div>
      </Dialog>
    </>
  );
}
