// Concede, asked twice: it cannot be taken back.
import { Portal } from "@solidjs/web";
import { createSignal } from "solid-js";
import { ConfirmDialog } from "../ui/ConfirmDialog";
import { MenuButton } from "./GameMenu";

export function ConcedeButton(props: { onConcede(): void }) {
  const [asking, setAsking] = createSignal(false);
  const concede = () => {
    setAsking(false);
    props.onConcede();
  };
  return (
    <>
      <MenuButton label="Concede" danger onClick={() => setAsking(true)} />
      {/* Out of the menu: a dialog inside a closed popover does not show. */}
      <Portal>
        <ConfirmDialog
          open={asking()}
          title="Concede the game?"
          body="Your opponent wins. This cannot be undone."
          action="Concede"
          cancel="Keep playing"
          onCancel={() => setAsking(false)}
          onConfirm={concede}
        />
      </Portal>
    </>
  );
}
