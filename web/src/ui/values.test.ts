import { describe, expect, test } from "vitest";
import { initials, parseFaction, pickRandomFaction, sliderPercent } from "./values";

describe("stored faction", () => {
  test("keeps a known faction", () => expect(parseFaction("zerg")).toBe("zerg"));
  test("falls back to terran for anything else", () => {
    expect(parseFaction(null)).toBe("terran");
    expect(parseFaction("orc")).toBe("terran");
  });
  test("random covers the whole range", () => {
    expect(pickRandomFaction(() => 0)).toBe("terran");
    expect(pickRandomFaction(() => 0.999)).toBe("protoss");
  });
});

describe("avatar initials", () => {
  test("first letters of the first two words", () => {
    expect(initials("Commander Mira Vale")).toBe("CM");
  });
  test("two letters of a single word", () => expect(initials(" vex ")).toBe("VE"));
  test("blank name", () => expect(initials("  ")).toBe("?"));
});

describe("slider fill", () => {
  test("position within the range", () => expect(sliderPercent(75, 50, 150)).toBe(25));
  test("clamps and survives an empty range", () => {
    expect(sliderPercent(200, 0, 100)).toBe(100);
    expect(sliderPercent(5, 5, 5)).toBe(0);
  });
});
