// Loading and saving map files through the dev server, and the dialogs those need.
import { createSignal } from "solid-js";
import type { EditorState } from "../editor/state";
import { createFileOpen, type FileLock } from "./file-open";
import { createFileSave } from "./file-save";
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

export interface Question {
  title: string;
  body: string;
  action: string;
  resolve: (yes: boolean) => void;
}

export type FileState = ReturnType<typeof createFileState>;

export function createFileState(page: EditorPage) {
  const [file, setFile] = createSignal<OpenFile>({
    name: null,
    etag: null,
    saved: page.present(),
    dropped_comments: 0,
    fresh: false,
  });
  // One file operation at a time: a second save would resend a stale etag, and a read finishing
  // after a save would show the wrong file.
  const lock: FileLock = { working: false };
  const dirty = () => file().saved !== page.present();
  const { asking, ask, answer } = createQuestion();

  const confirmDiscard = (): Promise<boolean> =>
    !dirty()
      ? Promise.resolve(true)
      : ask({
          title: "Discard unsaved changes?",
          body: "Your edits to this map will be lost.",
          action: "Discard",
        });

  const shared = { page, lock, file, setFile };
  const { open, refreshList, ...opening } = createFileOpen({ ...shared, confirmDiscard });
  const saving = createFileSave({ ...shared, ask, open, onCreated: () => void refreshList() });

  return { file, dirty, confirmDiscard, asking, answer, ...opening, ...saving };
}

// The question the player is answering in the confirm dialog, with the promise it settles.
function createQuestion() {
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
  return { asking, ask, answer };
}
