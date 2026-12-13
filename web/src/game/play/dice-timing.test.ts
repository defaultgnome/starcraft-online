import { describe, expect, it, vi } from "vitest";
import {
  addRolls,
  advance,
  empty_tray,
  rollMs,
  rolling,
  rolls_queued_max,
  settle,
} from "./dice-timing";
import type { Roll } from "./rolls";

const roll = (die: number): Roll => ({
  results: [die],
  player: 0,
  purpose: "hit",
  target_number: 4,
});

const hold_ms = 1700;

describe("dice timing", () => {
  it("scales the roll with the game speed", () => {
    expect(rollMs(100)).toBe(700);
    expect(rollMs(200)).toBe(350);
    expect(rollMs(25)).toBe(2800);
  });

  it("rolls one at a time: faces cycle, then hold, then the next", () => {
    const tray = addRolls(empty_tray, [roll(1), roll(2)], 0, false);
    expect(rolling(tray, 699, 700)).toBe(true);
    expect(rolling(tray, 700, 700)).toBe(false);
    expect(advance(tray, 700 + hold_ms - 1, 700, hold_ms)).toBe(tray);
    const next = advance(tray, 700 + hold_ms, 700, hold_ms);
    expect(next.settled).toEqual([roll(1)]);
    expect(next.queue).toEqual([roll(2)]);
    expect(rolling(next, 700 + hold_ms, 700)).toBe(true);
  });

  it("empties once the last roll has been held", () => {
    const tray = addRolls(empty_tray, [roll(1)], 0, false);
    expect(advance(tray, 700 + hold_ms, 700, hold_ms)).toEqual(empty_tray);
  });

  it("settles everything queued on a tap, then holds it", () => {
    const tray = settle(addRolls(empty_tray, [roll(1), roll(2)], 0, false), 100);
    expect(tray.queue).toEqual([]);
    expect(tray.settled).toEqual([roll(1), roll(2)]);
    expect(advance(tray, 100 + hold_ms - 1, 700, hold_ms)).toBe(tray);
    expect(advance(tray, 100 + hold_ms, 700, hold_ms)).toEqual(empty_tray);
  });

  it("settles at once when instant", () => {
    const tray = addRolls(empty_tray, [roll(3)], 0, true);
    expect(tray.queue).toEqual([]);
    expect(tray.settled).toEqual([roll(3)]);
  });

  it("keeps the running roll when more arrive", () => {
    const first = addRolls(empty_tray, [roll(1)], 0, false);
    const tray = addRolls(first, [roll(2)], 500, false);
    expect(tray.since_ms).toBe(0);
    expect(tray.queue).toEqual([roll(1), roll(2)]);
  });

  it("settles the oldest instantly past the queue limit, and forgets past it again", () => {
    const many = Array.from({ length: rolls_queued_max * 2 + 5 }, (_, at) => roll(at));
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const tray = addRolls(empty_tray, many, 0, false);
    addRolls(empty_tray, many, 0, true);
    expect(warn).toHaveBeenCalledTimes(1);
    warn.mockRestore();
    expect(tray.queue).toEqual(many.slice(-rolls_queued_max));
    expect(tray.settled).toEqual(many.slice(5, 5 + rolls_queued_max));
  });
});
