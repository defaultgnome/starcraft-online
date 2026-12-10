import { describe, expect, it } from "vitest";
import { dialogOpen, type KeyPress, playKeyOf } from "./play-keys";

const press: KeyPress = {
  code: "Enter",
  in_input: false,
  on_control: false,
  on_staged_option: false,
  modified: false,
  shift: false,
  dialog_open: false,
};

describe("playKeyOf", () => {
  it("maps H5's keys", () => {
    expect(playKeyOf(press)).toBe("confirm");
    expect(playKeyOf({ ...press, code: "Escape" })).toBe("back");
    expect(playKeyOf({ ...press, code: "KeyQ" })).toBe("previous");
    expect(playKeyOf({ ...press, code: "KeyR" })).toBe("next");
    expect(playKeyOf({ ...press, code: "Space" })).toBeNull();
  });

  it("leaves typing, modified keys and dialogs alone", () => {
    expect(playKeyOf({ ...press, in_input: true })).toBeNull();
    expect(playKeyOf({ ...press, modified: true })).toBeNull();
    expect(playKeyOf({ ...press, dialog_open: true })).toBeNull();
  });

  it("reads an open popover as a dialog", () => {
    const open = (query: string) => (query.includes("[popover]:popover-open") ? {} : null);
    expect(dialogOpen(open)).toBe(true);
    expect(dialogOpen(() => null)).toBe(false);
    for (const code of ["Escape", "Enter", "Digit1"]) {
      expect(playKeyOf({ ...press, code, dialog_open: dialogOpen(open) })).toBeNull();
    }
  });

  it("confirms from the option already staged, where a click would change nothing", () => {
    expect(playKeyOf({ ...press, on_control: true, on_staged_option: true })).toBe("confirm");
  });

  it("arms petals 1 to 9 from the digit row and the keypad", () => {
    expect(playKeyOf({ ...press, code: "Digit1" })).toEqual({ petal: 0 });
    expect(playKeyOf({ ...press, code: "Numpad9" })).toEqual({ petal: 8 });
    expect(playKeyOf({ ...press, code: "Digit0" })).toBeNull();
  });

  it("leaves digits to inputs, modified keys and dialogs", () => {
    for (const quiet of [{ in_input: true }, { modified: true }, { dialog_open: true }]) {
      expect(playKeyOf({ ...press, code: "Digit2", ...quiet })).toBeNull();
    }
  });

  it("leaves Enter to a focused control, whose own click wins", () => {
    expect(playKeyOf({ ...press, on_control: true })).toBeNull();
    expect(playKeyOf({ ...press, code: "Escape", on_control: true })).toBe("back");
  });
});

describe("the turn keys", () => {
  it("turn one step with comma and period, and a wide step with Shift", () => {
    expect(playKeyOf({ ...press, code: "Comma" })).toBe("turn_left");
    expect(playKeyOf({ ...press, code: "Period" })).toBe("turn_right");
    expect(playKeyOf({ ...press, code: "Comma", shift: true })).toBe("turn_left_wide");
    expect(playKeyOf({ ...press, code: "Period", shift: true })).toBe("turn_right_wide");
  });

  it("leaves Shift with the other keys to the page", () => {
    expect(playKeyOf({ ...press, shift: true })).toBeNull();
    expect(playKeyOf({ ...press, code: "Comma", modified: true })).toBeNull();
  });
});
