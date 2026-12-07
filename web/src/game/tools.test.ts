import { describe, expect, it } from "vitest";
import { keyLabel, toolForKey } from "./tools";

const controls = {
  ruler: "Tab",
  line_of_sight: "KeyS",
  grid: "KeyG",
  effects: "KeyE",
  zones: "KeyZ",
};
const press = { code: "KeyS", in_input: false, on_board: false, modified: false };

describe("toolForKey", () => {
  it("finds the bound tool", () => {
    expect(toolForKey(controls, press)).toBe("line_of_sight");
  });

  it("ignores typing, modified keys and unbound keys", () => {
    expect(toolForKey(controls, { ...press, in_input: true })).toBeNull();
    expect(toolForKey(controls, { ...press, modified: true })).toBeNull();
    expect(toolForKey(controls, { ...press, code: "KeyQ" })).toBeNull();
  });

  it("takes Tab only while the board has focus, so focus can still move", () => {
    expect(toolForKey(controls, { ...press, code: "Tab" })).toBeNull();
    expect(toolForKey(controls, { ...press, code: "Tab", on_board: true })).toBe("ruler");
  });
});

describe("keyLabel", () => {
  it("shortens key codes", () => {
    expect(["Tab", "KeyS", "Digit1"].map(keyLabel)).toEqual(["Tab", "S", "1"]);
  });
});
