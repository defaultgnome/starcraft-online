// Save as, and the "file changed on disk" choice.
import { createSignal } from "solid-js";
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { TextField } from "../../ui/TextField";
import { mapFileName } from "../files";
import type { FileState } from "./file-state";
import type { EditorPage } from "./page-state";

export function SaveAsDialog(props: { page: EditorPage; files: FileState }) {
  const [name, setName] = createSignal("");
  // Suggest a file name from the map's name each time the dialog opens.
  const suggested = () => props.files.file().name ?? mapFileName(props.page.present().name);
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
          props.files.saveAs(name() === "" ? suggested() : name());
          setName("");
        }}
      >
        <TextField
          label="File name (data/maps/NAME.zon)"
          value={name() === "" ? suggested() : name()}
          onInput={setName}
        />
        <div class="flex justify-end gap-3">
          <Button color="secondary" onClick={() => props.files.setSaveAsOpen(false)}>
            Cancel
          </Button>
          <Button type="submit">Save</Button>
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
          <Button color="secondary" onClick={() => void props.files.reloadConflict()}>
            Reload
          </Button>
          <Button color="danger" onClick={() => void props.files.overwriteConflict()}>
            Overwrite
          </Button>
        </div>
      </div>
    </Dialog>
  );
}
