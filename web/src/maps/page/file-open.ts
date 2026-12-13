// Which map files there are, and putting one of them (or a new map) in the editor.
import { createSignal } from "solid-js";
import { toast } from "../../ui/toast";
import { fromMapFile, type EditorState } from "../editor/state";
import { listMapFiles, MapFilesError, readMapFile } from "../files";
import { parseMapZon } from "../zon-parse";
import { describeCause } from "./file-logic";
import type { OpenFile } from "./file-state";
import type { EditorPage } from "./page-state";

/** One file operation at a time, shared by opening and saving. */
export interface FileLock {
  working: boolean;
}

export interface FileOpenOptions {
  page: EditorPage;
  lock: FileLock;
  file: () => OpenFile;
  setFile: (file: OpenFile) => void;
  confirmDiscard: () => Promise<boolean>;
}

export function createFileOpen({ page, lock, file, setFile, confirmDiscard }: FileOpenOptions) {
  const { files, available, refreshList } = createFileList();
  const [new_open, setNewOpen] = createSignal(false);

  /** The New dialog, after asking about unsaved edits. */
  const requestNew = async () => {
    if (await confirmDiscard()) setNewOpen(true);
  };

  const open = async (name: string): Promise<boolean> => {
    if (busyToast(lock)) return false;
    lock.working = true;
    try {
      return await load(name);
    } finally {
      lock.working = false;
    }
  };

  const load = async (name: string): Promise<boolean> => {
    const read = await readMap(name);
    if (read === null) return false;
    const { state, problems, etag, dropped_comments } = read;
    page.load(state);
    setFile({ name, etag, saved: page.present(), dropped_comments, fresh: false });
    for (const problem of problems) toast(problem, "error");
    window.history.replaceState(null, "", `?map=${encodeURIComponent(name)}`);
    return true;
  };

  const openChecked = async (name: string) => {
    if (name === file().name || lock.working || !(await confirmDiscard())) return;
    await open(name);
  };

  const startNew = (state: EditorState) => {
    if (busyToast(lock)) return;
    page.load(state);
    const saved = page.present();
    setFile({ name: null, etag: null, saved, dropped_comments: 0, fresh: false });
    window.history.replaceState(null, "", window.location.pathname);
    setNewOpen(false);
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
    new_open,
    setNewOpen,
    requestNew,
    refreshList,
    open,
    openChecked,
    startNew,
    start,
  };
}

function busyToast(lock: FileLock): boolean {
  if (lock.working) toast("Wait for the running save or open to finish", "error");
  return lock.working;
}

function createFileList() {
  const [files, setFiles] = createSignal<string[]>([]);
  const [available, setAvailable] = createSignal(true);

  const refreshList = async () => {
    try {
      setFiles(await listMapFiles());
      setAvailable(true);
    } catch (cause) {
      setAvailable(false);
      if (!(cause instanceof MapFilesError)) throw cause;
    }
  };

  return { files, available, refreshList };
}

/** Reads and parses a file; null after telling the player why not (`name.zon:line:col message`). */
async function readMap(name: string) {
  let text: string;
  let etag: string;
  try {
    ({ text, etag } = await readMapFile(name));
  } catch (cause) {
    toast(`Cannot open ${name}: ${describeCause(cause)}`, "error");
    return null;
  }
  const parsed = parseMapZon(text);
  if (!parsed.ok) {
    const { line, column, message } = parsed.error;
    toast(`${name}.zon:${line}:${column} ${message}`, "error");
    return null;
  }
  return {
    ...fromMapFile(parsed.value),
    etag,
    dropped_comments: parsed.value.dropped_comment_count,
  };
}
