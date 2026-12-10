// The play keys (H5): Enter confirm, Esc back, Q/R the previous and next Unit, 1-9 a petal of the
// action ring, comma and period turn what is staged left and right (Shift: a wide turn). Space
// (pass) is the board's, where holding it already pans.
import { onSettled } from "solid-js";
import { wide_step } from "./turn";

export interface KeyPress {
  code: string;
  in_input: boolean;
  /** On a button, link or other control that has its own answer to Enter. */
  on_control: boolean;
  /** That control is the option already staged, so its click would change nothing. */
  on_staged_option: boolean;
  /** Ctrl, Alt or Meta, or a held key repeating; Shift is `shift`. */
  modified: boolean;
  shift: boolean;
  dialog_open: boolean;
}

export type PlayKey =
  | "confirm"
  | "back"
  | "previous"
  | "next"
  | "turn_left"
  | "turn_right"
  | "turn_left_wide"
  | "turn_right_wide"
  | { petal: number };

const key_codes: Partial<Record<string, PlayKey>> = {
  Enter: "confirm",
  Escape: "back",
  KeyQ: "previous",
  KeyR: "next",
  Comma: "turn_left",
  Period: "turn_right",
};

export function playKeyOf(press: KeyPress): PlayKey | null {
  if (press.in_input || press.modified || press.dialog_open) return null;
  if (press.code === "Enter" && press.on_control && !press.on_staged_option) return null;
  const key = key_codes[press.code] ?? null;
  if (key === "turn_left" || key === "turn_right") return press.shift ? `${key}_wide` : key;
  // Shift belongs to the turn keys alone.
  if (press.shift) return null;
  const digit = /^(?:Digit|Numpad)([1-9])$/.exec(press.code)?.[1];
  if (digit !== undefined) return { petal: Number(digit) - 1 };
  return key;
}

/** A modal dialog or an open popover has the keys. */
export function dialogOpen(
  query: (selector: string) => unknown = (selector) => document.querySelector(selector),
): boolean {
  return query("dialog[open], [popover]:popover-open") !== null;
}

function pressOf(event: KeyboardEvent): KeyPress {
  const target = event.target instanceof Element ? event.target : null;
  return {
    code: event.code,
    in_input: !!target?.closest("input, textarea, select, [contenteditable]"),
    on_control: !!target?.closest("button, a, [role=button], summary"),
    on_staged_option: !!target?.closest("[data-option][aria-pressed=true]"),
    modified: event.metaKey || event.ctrlKey || event.altKey || event.repeat,
    shift: event.shiftKey,
    dialog_open: dialogOpen(),
  };
}

function listen(onKey: (event: KeyboardEvent) => void) {
  onSettled(() => {
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });
}

/** Drives the play keys while the caller is on screen (the petal keys are the ring's). */
export function usePlayKeys(play: {
  confirm(): void;
  back(): void;
  cycle(step: 1 | -1): void;
  turn(step: number): void;
}): void {
  listen((event) => {
    const key = playKeyOf(pressOf(event));
    if (key === "confirm") {
      event.preventDefault();
      play.confirm();
    }
    if (key === "back") play.back();
    if (key === "previous") play.cycle(-1);
    if (key === "next") play.cycle(1);
    if (typeof key === "string" && key.startsWith("turn_")) {
      const step = key.endsWith("_wide") ? wide_step : 1;
      play.turn(key.startsWith("turn_left") ? -step : step);
    }
  });
}

/** Drives the ring's digit keys: `fire(i)` for the petal at index `i`. */
export function usePetalKeys(fire: (index: number) => void): void {
  listen((event) => {
    const key = playKeyOf(pressOf(event));
    if (key !== null && typeof key === "object") fire(key.petal);
  });
}
