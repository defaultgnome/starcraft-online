import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import { keyLabel, rebind } from "./key-binding";

const controls = settings_default.controls;

describe("keyLabel", () => {
  it("reads like the key cap", () => {
    expect(keyLabel("KeyS")).toBe("S");
    expect(keyLabel("Digit4")).toBe("4");
    expect(keyLabel("Tab")).toBe("Tab");
    expect(keyLabel("ArrowUp")).toBe("Up");
    expect(keyLabel("ShiftLeft")).toBe("Shift Left");
    expect(keyLabel("Numpad4")).toBe("Numpad 4");
  });
});

describe("rebind", () => {
  it("gives the action its new key", () => {
    expect(rebind(controls, "ruler", "KeyR")).toEqual({ ...controls, ruler: "KeyR" });
  });

  it("swaps with the action that had the key", () => {
    expect(rebind(controls, "ruler", "KeyS")).toEqual({
      ...controls,
      ruler: "KeyS",
      line_of_sight: "Tab",
    });
  });

  it("refuses the fixed keys and unknown ones", () => {
    expect(rebind(controls, "ruler", "Space")).toBeNull();
    expect(rebind(controls, "ruler", "Escape")).toBeNull();
    expect(rebind(controls, "ruler", "")).toBeNull();
  });
});
