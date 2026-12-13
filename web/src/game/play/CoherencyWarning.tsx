// Asked before a move that removes Models is sent: out of Coherency (#79), a Charge Model with no
// legal position (C7), or no way out (R-063).
import { Show } from "solid-js";
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { counted } from "../../ui/values";
import type { Play, Warning } from "./play-state";

export function CoherencyWarning(props: { play: Play }) {
  return (
    <Dialog
      open={props.play.warning() !== null}
      onClose={() => props.play.dismiss()}
      title="Models will be removed"
    >
      <p>{reason(props.play.warning())}</p>
      <div class="mt-5 flex flex-wrap justify-end gap-2">
        <Show when={props.play.warning()?.choice} fallback={<RemoveAnyway play={props.play} />}>
          <Button size="small" color="danger" onClick={() => props.play.accept()}>
            Proceed
          </Button>
          {/* First in focus: Enter on a fresh pop-up must not remove anything. */}
          <Button size="small" autofocus onClick={() => props.play.mend()}>
            Auto coherency
          </Button>
          <Button
            size="small"
            color="secondary"
            aria-label="Go back"
            onClick={() => props.play.dismiss()}
          >
            X
          </Button>
        </Show>
      </div>
    </Dialog>
  );
}

function RemoveAnyway(props: { play: Play }) {
  const models = () => counted(props.play.warning()?.count ?? 0, "Model");
  const failed = () => props.play.warning()?.failed ?? false;
  return (
    <>
      <Button size="small" color="secondary" autofocus onClick={() => props.play.dismiss()}>
        Go back
      </Button>
      <Button size="small" color="danger" onClick={() => props.play.accept()}>
        Remove {models()} and {failed() ? "Disengage" : "move"}
      </Button>
    </>
  );
}

export function reason(warning: Warning | null): string {
  if (warning === null) return "";
  const { unit, count, failed, choice } = warning;
  if (choice) {
    const are = count === 1 ? "Model is" : "Models are";
    return `${count} of ${unit}'s ${are} out of coherency and will be killed.`;
  }
  if (failed) {
    return (
      `${unit}'s Leading Model has nowhere legal to Disengage to. ` +
      "The Disengage fails: that Model is removed and the Activation ends."
    );
  }
  // R-001: a Model is removed only when no legal position exists for it.
  const [them, it] = count === 1 ? ["that Model has", "it"] : ["those Models have", "them"];
  return (
    `${count} of ${unit}'s Models cannot end In Coherency. A Model is removed only if no ` +
    `legal position exists for it, and ${them} none. ` +
    `Go back to place ${it} yourself or change the move, or go on to remove ${it}.`
  );
}
