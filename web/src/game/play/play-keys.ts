// The play keys (H5): Enter confirm, Esc cancel, Q/R the previous and next Unit, comma and period
// turn what is staged left and right (Shift: a wide turn). Space (pass) is the board's, where
// holding it already pans.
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
  | "cancel"
  | "previous"
  | "next"
  | "turn_left"
  | "turn_right"
  | "turn_left_wide"
  | "turn_right_wide";

const key_codes: Partial<Record<string, PlayKey>> = {
  Enter: "confirm",
  Escape: "cancel",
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
  return press.shift ? null : key;
}

/** Drives the play keys while the caller is on screen. */
export function usePlayKeys(play: {
  confirm(): void;
  cancel(): void;
  cycle(step: 1 | -1): void;
  turn(step: number): void;
}): void {
  const onKey = (event: KeyboardEvent) => {
    const target = event.target instanceof Element ? event.target : null;
    const key = playKeyOf({
      code: event.code,
      in_input: !!target?.closest("input, textarea, select, [contenteditable]"),
      on_control: !!target?.closest("button, a, [role=button], summary"),
      on_staged_option: !!target?.closest("[data-option][aria-pressed=true]"),
      modified: event.metaKey || event.ctrlKey || event.altKey || event.repeat,
      shift: event.shiftKey,
      dialog_open: document.querySelector("dialog[open]") !== null,
    });
    if (key === "confirm") {
      event.preventDefault();
      play.confirm();
    }
    if (key === "cancel") play.cancel();
    if (key === "previous") play.cycle(-1);
    if (key === "next") play.cycle(1);
    if (key?.startsWith("turn_")) {
      const step = key.endsWith("_wide") ? wide_step : 1;
      play.turn(key.startsWith("turn_left") ? -step : step);
    }
  };
  onSettled(() => {
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });
}
