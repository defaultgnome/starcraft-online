import { describe, expect, test } from "vitest";
import {
  customFrom,
  initials,
  limitsLabel,
  parseFaction,
  pickRandomFaction,
  scaleLabel,
  sliderPercent,
} from "./values";

describe("limits", () => {
  test("a scale is named, Custom shows both limits", () => {
    expect(limitsLabel({ scale: "skirmish" })).toBe("Skirmish");
    expect(limitsLabel({ scale: "standard" })).toBe("Standard");
    expect(limitsLabel({ custom: { minerals_max: 1500, gas_max: 150 } })).toBe("Custom 1.5K / 150");
  });
  test("a game without a scale is Custom", () => {
    expect(scaleLabel(null)).toBe("Custom");
    expect(scaleLabel("standard")).toBe("Standard");
  });
  test("choosing Custom starts from the current limits", () => {
    expect(customFrom({ scale: "skirmish" })).toEqual({ minerals_max: 1000, gas_max: 100 });
    expect(customFrom({ scale: "standard" })).toEqual({ minerals_max: 2000, gas_max: 200 });
    const own = { minerals_max: 500, gas_max: 7 };
    expect(customFrom({ custom: own })).toBe(own);
  });
});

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
