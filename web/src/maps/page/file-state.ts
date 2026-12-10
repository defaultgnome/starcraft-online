// Loading and saving map files through the dev server, and the dialogs those need.
import { createSignal, flush } from "solid-js";
import { toast } from "../../ui/toast";
import { fromMapFile, toMapFile, type EditorState } from "../editor/state";
import { isMapFileName, listMapFiles, MapFilesError, readMapFile, writeMapFile } from "../files";
import { parseMapZon } from "../zon-parse";
import { serializeMapZon } from "../zon-serialize";
import { readsBack, savedMessage, writeFailureAction } from "./file-logic";
import type { EditorPage } from "./page-state";

export interface OpenFile {
  /** Null for a map not saved yet. */
  name: string | null;
  etag: string | null;
  /** The state as last loaded or saved; the page is dirty while the present differs. */
  saved: EditorState | null;
  dropped_comments: number;
  /** Set after the first save of a new file: it still has to be registered by hand. */
  fresh: boolean;
}

interface Question {
  title: string;
  body: string;
  action: string;
  resolve: (yes: boolean) => void;
}

export type FileState = ReturnType<typeof createFileState>;

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createFileState(page: EditorPage) {
  const [files, setFiles] = createSignal<string[]>([]);
  const [available, setAvailable] = createSignal(true);
  const [file, setFile] = createSignal<OpenFile>({
    name: null,
    etag: null,
    saved: page.present(),
    dropped_comments: 0,
    fresh: false,
  });
  // One file operation at a time: a second save would resend a stale etag, and a read finishing
  // after a save would show the wrong file.
  let working = false;
  const [conflict, setConflict] = createSignal<string | null>(null);
  const [save_as_open, setSaveAsOpen] = createSignal(false);
  const [new_open, setNewOpen] = createSignal(false);

  const dirty = () => file().saved !== page.present();

  // The question the player is answering in the confirm dialog, with the promise it settles.
  const [asking, setAsking] = createSignal<Question | null>(null);
  const ask = (question: Omit<Question, "resolve">) =>
    new Promise<boolean>((resolve) => {
      asking()?.resolve(false);
      setAsking({ ...question, resolve });
    });
  const answer = (yes: boolean) => {
    const question = asking();
    setAsking(null);
    question?.resolve(yes);
  };

  const confirmDiscard = (): Promise<boolean> =>
    !dirty()
      ? Promise.resolve(true)
      : ask({
          title: "Discard unsaved changes?",
          body: "Your edits to this map will be lost.",
          action: "Discard",
        });

  /** The New dialog, after asking about unsaved edits. */
  const requestNew = async () => {
    if (await confirmDiscard()) setNewOpen(true);
  };

  const refreshList = async () => {
    try {
      setFiles(await listMapFiles());
      setAvailable(true);
    } catch (cause) {
      setAvailable(false);
      if (!(cause instanceof MapFilesError)) throw cause;
    }
  };

  const busyToast = (): boolean => {
    if (working) toast("Wait for the running save or open to finish", "error");
    return working;
  };

  /** Reads, parses and shows a file. Parse errors read `name.zon:line:col message`. */
  const open = async (name: string): Promise<boolean> => {
    if (busyToast()) return false;
    working = true;
    try {
      return await load(name);
    } finally {
      working = false;
    }
  };

  const load = async (name: string): Promise<boolean> => {
    let text: string;
    let etag: string;
    try {
      ({ text, etag } = await readMapFile(name));
    } catch (cause) {
      toast(`Cannot open ${name}: ${describe(cause)}`, "error");
      return false;
    }
    const parsed = parseMapZon(text);
    if (!parsed.ok) {
      const { line, column, message } = parsed.error;
      toast(`${name}.zon:${line}:${column} ${message}`, "error");
      return false;
    }
    const { state, problems } = fromMapFile(parsed.value);
    page.load(state);
    setFile({
      name,
      etag,
      saved: page.present(),
      dropped_comments: parsed.value.dropped_comment_count,
      fresh: false,
    });
    for (const problem of problems) toast(problem, "error");
    window.history.replaceState(null, "", `?map=${encodeURIComponent(name)}`);
    return true;
  };

  const openChecked = async (name: string) => {
    if (name === file().name || working || !(await confirmDiscard())) return;
    await open(name);
  };

  const startNew = (state: EditorState) => {
    if (busyToast()) return;
    page.load(state);
    setFile({
      name: null,
      etag: null,
      saved: page.present(),
      dropped_comments: 0,
      fresh: false,
    });
    window.history.replaceState(null, "", window.location.pathname);
    setNewOpen(false);
  };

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
    if (working) return;
    const text = renderText(page.present());
    if (text === null) return;
    const at_save = page.present();
    working = true;
    let failure: unknown = null;
    try {
      const written = await writeMapFile(name, text, etag);
      const was_new = etag === null;
      setFile({ name, etag: written.etag, saved: at_save, dropped_comments: 0, fresh: was_new });
      window.history.replaceState(null, "", `?map=${encodeURIComponent(name)}`);
      toast(savedMessage(name, page.problems().length), "ok");
      if (was_new) void refreshList();
    } catch (cause) {
      failure = cause;
    } finally {
      working = false;
    }
    // Handled after the release: the 412 path starts another write.
    if (failure !== null) await handleWriteFailure(failure, name);
    flush();
  };

  const handleWriteFailure = async (cause: unknown, name: string) => {
    const action = writeFailureAction(cause instanceof MapFilesError ? cause.status : null);
    if (action === "conflict") setConflict(name);
    else if (action === "confirm_overwrite") await overwriteExisting(name);
    else toast(`Cannot save: ${describe(cause)}`, "error");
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
      toast(`Cannot save: ${describe(cause)}`, "error");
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

  /** Opens `?map=` or the first file once the list is in. */
  const start = async () => {
    await refreshList();
    if (!available()) return;
    const asked = new URLSearchParams(window.location.search).get("map");
    const first = files()[0];
    const name = asked !== null && files().includes(asked) ? asked : first;
    if (name !== undefined) await open(name);
  };

  return {
    files,
    available,
    file,
    dirty,
    conflict,
    save_as_open,
    setSaveAsOpen,
    new_open,
    setNewOpen,
    confirmDiscard,
    requestNew,
    asking,
    answer,
    openChecked,
    startNew,
    save,
    saveAs,
    closeConflict: () => setConflict(null),
    overwriteConflict,
    reloadConflict,
    start,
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

function describe(cause: unknown): string {
  return cause instanceof Error ? cause.message : String(cause);
}
