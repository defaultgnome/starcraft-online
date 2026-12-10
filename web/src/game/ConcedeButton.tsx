// Concede, asked twice: it cannot be taken back.
import { createSignal } from "solid-js";
import { Button } from "../ui/Button";
import { ConfirmDialog } from "../ui/ConfirmDialog";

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
      <Button size="small" color="danger" onClick={() => setAsking(true)}>
        Concede
      </Button>
      <ConfirmDialog
        open={asking()}
        title="Concede the game?"
        body={
          props.recorded
            ? "The game ends. The recorded result stays."
            : "Your opponent wins. This cannot be undone."
        }
        action="Concede"
        cancel="Keep playing"
        onCancel={() => setAsking(false)}
        onConfirm={concede}
      />
    </>
  );
}
