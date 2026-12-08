import { describe, expect, it } from "vitest";
import { keyLabel } from "./key-label";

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
