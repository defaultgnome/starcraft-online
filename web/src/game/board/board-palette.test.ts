import { afterEach, expect, test, vi } from "vitest";
import theme from "../../styles/theme.css?raw";
import { readBoardPalette, seatOf } from "./board-palette";

afterEach(() => vi.unstubAllGlobals());

test("a chosen colour wins; without one, seat 1 is red", () => {
  expect(seatOf("red", 0)).toBe("red");
  expect(seatOf("blue", 1)).toBe("blue");
  expect(seatOf(null, 1)).toBe("red");
  expect(seatOf(null, 0)).toBe("blue");
});

test("no theme can recolour the board: its tokens are its own, each defined once", () => {
  const read = new Set<string>();
  vi.stubGlobal("getComputedStyle", () => ({
    getPropertyValue: (name: string) => {
      read.add(name);
      return name;
    },
  }));
  readBoardPalette({} as Element);
  expect(read.size).toBeGreaterThan(0);
  for (const token of read) {
    expect(token).toMatch(/^--(map|seat)-/);
    expect(theme.split(`${token}:`)).toHaveLength(2);
  }
});

test("the field edge is black", () => {
  expect(theme).toMatch(/--map-edge:#0{3}[;}]/);
});
