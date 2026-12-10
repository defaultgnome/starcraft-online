// Save as, and the "file changed on disk" choice.
import { createEffect, createSignal } from "solid-js";
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { TextField } from "../../ui/TextField";
import { isMapFileName, mapFileName } from "../files";
import type { FileState } from "./file-state";
import type { EditorPage } from "./page-state";

export function SaveAsDialog(props: { page: EditorPage; files: FileState }) {
  // Null until the player types: the field then shows the suggestion, and may be emptied.
  const [name, setName] = createSignal<string | null>(null);
  const [error, setError] = createSignal("");
  const suggested = () => props.files.file().name ?? mapFileName(props.page.present().name);
  const shown = () => name() ?? suggested();
  // Each opening starts from the suggestion again.
  createEffect(
    () => props.files.save_as_open(),
    (open) => {
      if (!open) return;
      setName(null);
      setError("");
    },
  );
  return (
    <Dialog
      open={props.files.save_as_open()}
      onClose={() => props.files.setSaveAsOpen(false)}
      title="Save as"
    >
      <form
        class="flex flex-col gap-4"
        onSubmit={(event) => {
          event.preventDefault();
          if (!isMapFileName(shown())) {
            setError("Use a to z, 0 to 9 and _ only, 1 to 64 characters");
            return;
          }
          props.files.saveAs(shown());
        }}
      >
        <TextField
          label="File name (data/maps/NAME.zon)"
          value={shown()}
          onInput={(value) => {
            setName(value);
            setError("");
          }}
          error={error()}
        />
        <div class="flex justify-end gap-3">
          <Button size="small" color="secondary" onClick={() => props.files.setSaveAsOpen(false)}>
            Cancel
          </Button>
          <Button size="small" type="submit">
            Save
          </Button>
        </div>
      </form>
    </Dialog>
  );
}

export function ConflictDialog(props: { files: FileState }) {
  const name = () => props.files.conflict();
  return (
    <Dialog
      open={name() !== null}
      onClose={() => props.files.closeConflict()}
      title="File changed on disk"
    >
      <div class="flex flex-col gap-4">
        <p>
          {name()}.zon was changed since you opened it. Reload to take the disk version (your edits
          are lost), or overwrite it with yours.
        </p>
        <div class="flex justify-end gap-3">
          <Button
            size="small"
            color="secondary"
            autofocus
            onClick={() => props.files.closeConflict()}
          >
            Cancel
          </Button>
          <Button size="small" color="secondary" onClick={() => void props.files.reloadConflict()}>
            Reload
          </Button>
          <Button size="small" color="danger" onClick={() => void props.files.overwriteConflict()}>
            Overwrite
          </Button>
        </div>
      </div>
    </Dialog>
  );
}

/** The app's own yes/no question (discard edits, overwrite a file). Cancel has the focus. */
export function ConfirmDialog(props: { files: FileState }) {
  const question = () => props.files.asking();
  return (
    <Dialog
      open={question() !== null}
      onClose={() => props.files.answer(false)}
      title={question()?.title ?? ""}
    >
      <div class="flex flex-col gap-4">
        <p>{question()?.body}</p>
        <div class="flex justify-end gap-3">
          <Button
            size="small"
            color="secondary"
            autofocus
            onClick={() => props.files.answer(false)}
          >
            Cancel
          </Button>
          <Button size="small" color="danger" onClick={() => props.files.answer(true)}>
            {question()?.action}
          </Button>
        </div>
      </div>
    </Dialog>
  );
}
