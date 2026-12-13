// Writing the map to its file, and the questions a refused write raises.
import { createSignal, flush } from "solid-js";
import { toast } from "../../ui/toast";
import { toMapFile, type EditorState } from "../editor/state";
import { isMapFileName, MapFilesError, readMapFile, writeMapFile } from "../files";
import { serializeMapZon } from "../zon-serialize";
import { describeCause, readsBack, savedMessage, writeFailureAction } from "./file-logic";
import type { FileLock } from "./file-open";
import type { OpenFile, Question } from "./file-state";
import type { EditorPage } from "./page-state";

export interface FileSaveOptions {
  page: EditorPage;
  lock: FileLock;
  file: () => OpenFile;
  setFile: (file: OpenFile) => void;
  ask: (question: Omit<Question, "resolve">) => Promise<boolean>;
  open: (name: string) => Promise<boolean>;
  /** A new file is in the directory. */
  onCreated: () => void;
}

export function createFileSave(options: FileSaveOptions) {
  const { page, lock, file, setFile } = options;
  const [save_as_open, setSaveAsOpen] = createSignal(false);

  /** Save: the open file, or the Save as dialog for a map with no file yet. */
  const save = () => {
    const name = file().name;
    if (name === null) setSaveAsOpen(true);
    else void write(name, file().etag);
  };

  /** Writes a new file; the dialog stays open on a bad name (it shows the reason itself). */
  const saveAs = (name: string) => {
    if (!isMapFileName(name)) return;
    setSaveAsOpen(false);
    void write(name, null);
  };

  const write = async (name: string, etag: string | null) => {
    if (lock.working) return;
    const text = renderText(page.present());
    if (text === null) return;
    const at_save = page.present();
    lock.working = true;
    let failure: unknown = null;
    try {
      const written = await writeMapFile(name, text, etag);
      const was_new = etag === null;
      setFile({ name, etag: written.etag, saved: at_save, dropped_comments: 0, fresh: was_new });
      window.history.replaceState(null, "", `?map=${encodeURIComponent(name)}`);
      toast(savedMessage(name, page.problems().length), "ok");
      if (was_new) options.onCreated();
    } catch (cause) {
      failure = cause;
    } finally {
      lock.working = false;
    }
    // Handled after the release: the 412 path starts another write.
    if (failure !== null) await refusals.handle(failure, name);
    flush();
  };

  const refusals = createWriteRefusals({ ask: options.ask, open: options.open, write });
  const { handle: _, ...conflicts } = refusals;

  return { save_as_open, setSaveAsOpen, save, saveAs, ...conflicts };
}

interface WriteRefusalOptions extends Pick<FileSaveOptions, "ask" | "open"> {
  write: (name: string, etag: string | null) => Promise<void>;
}

function createWriteRefusals({ ask, open, write }: WriteRefusalOptions) {
  const [conflict, setConflict] = createSignal<string | null>(null);

  const handle = async (cause: unknown, name: string) => {
    const action = writeFailureAction(cause instanceof MapFilesError ? cause.status : null);
    if (action === "conflict") setConflict(name);
    else if (action === "confirm_overwrite") await overwriteExisting(name);
    else toast(`Cannot save: ${describeCause(cause)}`, "error");
  };

  /** "Save as" onto a name that exists: ask, then write against the file's current etag. */
  const overwriteExisting = async (name: string) => {
    const yes = await ask({
      title: "Overwrite file?",
      body: `${name}.zon already exists. Overwrite it?`,
      action: "Overwrite",
    });
    if (!yes) return;
    await overwrite(name);
  };

  /** Takes the file's current etag, then writes over it. */
  const overwrite = async (name: string) => {
    setConflict(null);
    try {
      const current = await readMapFile(name);
      await write(name, current.etag);
    } catch (cause) {
      toast(`Cannot save: ${describeCause(cause)}`, "error");
    }
  };

  const overwriteConflict = async () => {
    const name = conflict();
    if (name !== null) await overwrite(name);
  };

  const reloadConflict = async () => {
    const name = conflict();
    setConflict(null);
    if (name !== null) await open(name);
  };

  return {
    handle,
    conflict,
    closeConflict: () => setConflict(null),
    overwriteConflict,
    reloadConflict,
  };
}

/** The file text, or null after telling the player why it cannot be written. */
function renderText(state: EditorState): string | null {
  const { map, comments } = toMapFile(state);
  let text: string;
  try {
    text = serializeMapZon(map, comments);
  } catch (cause) {
    // A line over 100 columns (a very long name or art path) is the one expected failure.
    if (cause instanceof RangeError) {
      toast(`Cannot save: ${cause.message}`, "error");
      return null;
    }
    throw cause;
  }
  if (!readsBack(text, map)) {
    toast("Cannot save: the file text does not read back as this map (a bug)", "error");
    return null;
  }
  return text;
}
