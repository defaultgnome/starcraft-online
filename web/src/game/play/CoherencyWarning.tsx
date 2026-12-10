// Asked before a path that removes Models is sent: no Coherency (C7), or no way out (R-063).
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { counted } from "../../ui/values";
import type { Play, Warning } from "./play-state";

export function CoherencyWarning(props: { play: Play }) {
  const count = () => props.play.warning()?.count ?? 0;
  const models = () => counted(count(), "Model");
  const failed = () => props.play.warning()?.failed ?? false;
  return (
    <Dialog
      open={props.play.warning() !== null}
      onClose={() => props.play.dismiss()}
      title="Models will be removed"
    >
      <p>{reason(props.play.warning())}</p>
      <div class="mt-5 flex flex-wrap justify-end gap-2">
        {/* First in focus: Enter on a fresh pop-up must not remove anything. */}
        <Button size="small" color="secondary" autofocus onClick={() => props.play.dismiss()}>
          Go back
        </Button>
        <Button size="small" color="danger" onClick={() => props.play.accept()}>
          Remove {models()} and {failed() ? "Disengage" : "move"}
        </Button>
      </div>
    </Dialog>
  );
}

export function reason(warning: Warning | null): string {
  if (warning === null) return "";
  const { unit, count, failed } = warning;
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
