// The play keys (H5): Enter confirm, Esc cancel, Q/R the previous and next Unit. Space (pass)
// is the board's, where holding it already pans.
import { onSettled } from "solid-js";

export interface KeyPress {
  code: string;
  in_input: boolean;
  /** On a button, link or other control that has its own answer to Enter. */
  on_control: boolean;
  /** That control is the option already staged, so its click would change nothing. */
  on_staged_option: boolean;
  modified: boolean;
  dialog_open: boolean;
}

export type PlayKey = "confirm" | "cancel" | "previous" | "next";

const key_codes: Partial<Record<string, PlayKey>> = {
  Enter: "confirm",
  Escape: "cancel",
  KeyQ: "previous",
  KeyR: "next",
};

export function playKeyOf(press: KeyPress): PlayKey | null {
  if (press.in_input || press.modified || press.dialog_open) return null;
  if (press.code === "Enter" && press.on_control && !press.on_staged_option) return null;
  return key_codes[press.code] ?? null;
}

/** Drives the play keys while the caller is on screen. */
export function usePlayKeys(play: {
  confirm(): void;
  cancel(): void;
  cycle(step: 1 | -1): void;
}): void {
  const onKey = (event: KeyboardEvent) => {
    const target = event.target instanceof Element ? event.target : null;
    const key = playKeyOf({
      code: event.code,
      in_input: !!target?.closest("input, textarea, select, [contenteditable]"),
      on_control: !!target?.closest("button, a, [role=button], summary"),
      on_staged_option: !!target?.closest("[data-option][aria-pressed=true]"),
      modified: event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || event.repeat,
      dialog_open: document.querySelector("dialog[open]") !== null,
    });
    if (key === "confirm") {
      event.preventDefault();
      play.confirm();
    }
    if (key === "cancel") play.cancel();
    if (key === "previous") play.cycle(-1);
    if (key === "next") play.cycle(1);
  };
  onSettled(() => {
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });
}
