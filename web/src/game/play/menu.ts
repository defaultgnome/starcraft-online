// What a pick asks beside the board: rows of entries, and a line about them.
import { createSignal } from "solid-js";

export interface MenuEntry {
  label: string;
  selected: boolean;
  choose: () => void;
  /** `false`: picks or edits a list, so clicking it again never sends. Default: it sends. */
  fires?: false;
  /** Selected but not yet sendable: clicking it again does nothing. */
  blocked?: boolean;
  /** Tapped on the board: the panel keeps it for keyboard and screen readers only. */
  onBoard?: true;
}

export interface Menu {
  rows: MenuEntry[][];
  note: string | null;
}

/** Nothing of the menu is for the eye: its entries are tapped on the board and it has no note. */
export function menuQuiet(menu: Menu): boolean {
  return !menu.note && menu.rows.every((row) => row.every((entry) => entry.onBoard));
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
