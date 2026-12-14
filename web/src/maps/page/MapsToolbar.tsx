// File and history controls above the canvas, and what the player should know about the file.
import { For, Show } from "solid-js";
import { Button } from "../../ui/Button";
import { mod_label } from "../../platform";
import { Toggle } from "../../ui/Toggle";
import { counted } from "../../ui/values";
import type { FileState } from "./file-state";
import type { EditorPage } from "./page-state";
import { setZoomLocked, zoom_locked } from "./zoom-lock";

export function MapsToolbar(props: { page: EditorPage; files: FileState }) {
  const { page, files } = props;
  return (
    <div class="flex flex-wrap items-center gap-3">
      <label class="flex items-center gap-2">
        <span class="cap t1">Map file</span>
        <select
          class="inp text-t0 w-48 outline-none"
          aria-label="Map file"
          disabled={!files.available() || files.files().length === 0}
          value={files.file().name ?? ""}
          onChange={(event) => {
            const name = event.currentTarget.value;
            if (name !== "") void files.openChecked(name);
            // Back to the open file if the player declined to discard.
            event.currentTarget.value = files.file().name ?? "";
          }}
        >
          <option class="bg-bg1" value="" disabled>
            (unsaved map)
          </option>
          <For each={files.files()}>
            {(name) => (
              <option class="bg-bg1" value={name}>
                {name}
              </option>
            )}
          </For>
        </select>
      </label>
      <Button size="small" onClick={() => void files.requestNew()}>
        New
      </Button>
      <Button size="small" disabled={!files.available()} onClick={() => files.save()}>
        Save ({mod_label}+S)
      </Button>
      <Button size="small" disabled={!files.available()} onClick={() => files.setSaveAsOpen(true)}>
        Save as
      </Button>
      <Button size="small" disabled={!page.can_undo()} onClick={() => page.undoEdit()}>
        Undo ({mod_label}+Z)
      </Button>
      <Button size="small" disabled={!page.can_redo()} onClick={() => page.redoEdit()}>
        Redo ({mod_label}+Y)
      </Button>
      <Button size="small" onClick={() => page.fit()}>
        Fit view
      </Button>
      {/* biome-ignore lint/a11y/noLabelWithoutControl: the Toggle is a button */}
      <label class="flex items-center gap-2 text-[13px]">
        <Toggle label="Lock zoom" checked={zoom_locked()} onChange={setZoomLocked} />
        Lock zoom
      </label>
      {/* Always rendered with a fixed width, so the status text beside it does not shift. */}
      <span class="tl min-w-[9.5rem] text-[13px]" role="status">
        {files.dirty() ? "● Unsaved changes" : ""}
      </span>
      <Status files={files} />
    </div>
  );
}

function Status(props: { files: FileState }) {
  const files = props.files;
  return (
    <div class="t1 flex flex-col text-[13px]" aria-live="polite">
      <Show when={!files.available()}>
        <span>
          Map files need <code>pnpm dev</code>: the file list could not be read.
        </span>
      </Show>
      <Show when={files.file().dropped_comments > 0}>
        <span>{counted(files.file().dropped_comments, "comment")} will be lost on save.</span>
      </Show>
      <Show when={files.file().fresh}>
        <span>
          New file: register it in <code>data/data.zig</code> <code>maps</code> by hand.
        </span>
      </Show>
    </div>
  );
}
