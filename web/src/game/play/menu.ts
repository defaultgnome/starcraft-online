// What a pick asks beside the board: rows of entries, and a line about them.
import { createSignal } from "solid-js";

export interface MenuEntry {
  label: string;
  selected: boolean;
  choose: () => void;
  /** `false`: picks or edits a list, so clicking it again never sends. Default: it sends. */
  fires?: false;
}

export interface Menu {
  rows: MenuEntry[][];
  note: string | null;
  /** What a cost still needs paid, e.g. "2 CP"; the side column asks for it in cards. */
  pay?: string | null;
}

/** A pick's state: `now` for the events of one tick, `read` for what is shown. */
export function createHeld<T>() {
  let value: T | null = null;
  const [read, setRead] = createSignal<{ value: T | null }>({ value: null }, { ownedWrite: true });
  return {
    read: () => read().value,
    now: () => value,
    set(next: T | null) {
      value = next;
      setRead({ value: next });
    },
  };
}
