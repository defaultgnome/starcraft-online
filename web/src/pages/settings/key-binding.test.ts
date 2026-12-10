import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import { rebind } from "./key-binding";

const controls = settings_default.controls;

describe("rebind", () => {
  it("gives the action its new key", () => {
    expect(rebind(controls, "ruler", "KeyB")).toEqual({ ...controls, ruler: "KeyB" });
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
    expect(rebind(controls, "ruler", "Enter")).toBeNull();
    expect(rebind(controls, "ruler", "KeyQ")).toBeNull();
    expect(rebind(controls, "ruler", "KeyR")).toBeNull();
    expect(rebind(controls, "ruler", "Comma")).toBeNull();
    expect(rebind(controls, "ruler", "Period")).toBeNull();
    expect(rebind(controls, "ruler", "")).toBeNull();
  });
});
