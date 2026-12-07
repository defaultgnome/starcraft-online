import { describe, expect, it } from "vitest";
import { menuIndex } from "./menu-keys";

describe("menuIndex", () => {
  it("wraps with the arrows and jumps with Home and End", () => {
    expect(menuIndex("ArrowDown", 2, 3)).toBe(0);
    expect(menuIndex("ArrowUp", 0, 3)).toBe(2);
    expect(menuIndex("ArrowUp", -1, 3)).toBe(2);
    expect(menuIndex("Home", 2, 3)).toBe(0);
    expect(menuIndex("End", 0, 3)).toBe(2);
    expect(menuIndex("a", 1, 3)).toBeNull();
  });
});
