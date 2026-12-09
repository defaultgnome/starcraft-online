// Asked before a path that removes Models is sent: no Coherency (C7), or no way out (R-063).
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import type { Play, Warning } from "./play-state";

export function CoherencyWarning(props: { play: Play }) {
  const count = () => props.play.warning()?.count ?? 0;
  const models = () => (count() === 1 ? "1 Model" : `${count()} Models`);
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

function reason(warning: Warning | null): string {
  if (warning === null) return "";
  const { unit, count, failed } = warning;
  if (failed) {
    return (
      `${unit}'s Leading Model has nowhere legal to Disengage to. ` +
      "The Disengage fails: that Model is removed and the Activation ends."
    );
  }
  const removed = count === 1 ? "It is" : "They are";
  // R-001: the engine removes a Model only when no legal position exists; a player may place
  // trailing Models by hand (R-081).
  return (
    `${count} of ${unit}'s Models have no legal position In Coherency. ${removed} removed ` +
    "only if you go on: go back and drag a Model with no place to somewhere legal yourself."
  );
}
