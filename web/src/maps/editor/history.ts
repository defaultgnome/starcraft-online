// Undo and redo over immutable states.
import { history_length_max } from "../limits";
import { at } from "./assert";
import type { EditorState } from "./state";

export interface History {
  past: EditorState[];
  present: EditorState;
  future: EditorState[];
}

export function startHistory(state: EditorState): History {
  return { past: [], present: state, future: [] };
}

/** Records `state` as the present; drops the oldest step past `history_length_max`. */
export function commit(history: History, state: EditorState): History {
  const past = [...history.past, history.present].slice(-history_length_max);
  return { past, present: state, future: [] };
}

export function undo(history: History): History {
  if (!canUndo(history)) return history;
  const previous = at(history.past, history.past.length - 1);
  return {
    past: history.past.slice(0, -1),
    present: previous,
    future: [history.present, ...history.future],
  };
}

export function redo(history: History): History {
  if (!canRedo(history)) return history;
  const next = at(history.future, 0);
  return {
    past: [...history.past, history.present],
    present: next,
    future: history.future.slice(1),
  };
}

export function canUndo(history: History): boolean {
  return history.past.length > 0;
}

export function canRedo(history: History): boolean {
  return history.future.length > 0;
}
