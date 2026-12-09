import { describe, expect, it } from "vitest";
import { type KeyPress, playKeyOf } from "./play-keys";

const press: KeyPress = {
  code: "Enter",
  in_input: false,
  on_control: false,
  on_staged_option: false,
  modified: false,
  dialog_open: false,
};

describe("playKeyOf", () => {
  it("maps H5's keys", () => {
    expect(playKeyOf(press)).toBe("confirm");
    expect(playKeyOf({ ...press, code: "Escape" })).toBe("cancel");
    expect(playKeyOf({ ...press, code: "KeyQ" })).toBe("previous");
    expect(playKeyOf({ ...press, code: "KeyR" })).toBe("next");
    expect(playKeyOf({ ...press, code: "Space" })).toBeNull();
  });

  it("leaves typing, modified keys and dialogs alone", () => {
    expect(playKeyOf({ ...press, in_input: true })).toBeNull();
    expect(playKeyOf({ ...press, modified: true })).toBeNull();
    expect(playKeyOf({ ...press, dialog_open: true })).toBeNull();
  });

  it("confirms from the option already staged, where a click would change nothing", () => {
    expect(playKeyOf({ ...press, on_control: true, on_staged_option: true })).toBe("confirm");
  });

  it("leaves Enter to a focused control, whose own click wins", () => {
    expect(playKeyOf({ ...press, on_control: true })).toBeNull();
    expect(playKeyOf({ ...press, code: "Escape", on_control: true })).toBe("cancel");
  });
});
