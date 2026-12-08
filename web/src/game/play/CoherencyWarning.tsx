// C7: asked before a path that removes Models is sent.
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import type { Play } from "./play-state";

export function CoherencyWarning(props: { play: Play }) {
  const count = () => props.play.warning()?.count ?? 0;
  const models = () => (count() === 1 ? "1 Model" : `${count()} Models`);
  return (
    <Dialog
      open={props.play.warning() !== null}
      onClose={() => props.play.dismiss()}
      title="Models will be removed"
    >
      <p>
        {count()} of {props.play.warning()?.unit}'s Models cannot be placed in Coherency, even after
        three placement orders. {count() === 1 ? "It is" : "They are"} removed if you go on.
      </p>
      <div class="mt-5 flex flex-wrap justify-end gap-2">
        {/* First in focus: Enter on a fresh pop-up must not remove anything. */}
        <Button size="small" color="secondary" autofocus onClick={() => props.play.dismiss()}>
          Go back
        </Button>
        <Button size="small" color="danger" onClick={() => props.play.accept()}>
          Remove {models()} and move
        </Button>
      </div>
    </Dialog>
  );
}
