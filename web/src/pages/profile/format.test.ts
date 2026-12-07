import { describe, expect, it } from "vitest";
import { joined, lastSeen, winRate } from "./format";

const day_s = 86_400;
const now_s = Date.UTC(2026, 11, 7) / 1000;

describe("profile format", () => {
  it("rounds the win rate down, and has none before the first game", () => {
    expect(winRate({ games: 143, wins: 100, losses: 43 })).toBe("69%");
    expect(winRate({ games: 0, wins: 0, losses: 0 })).toBe("—");
  });

  it("names the month someone joined", () => {
    expect(joined(Date.UTC(2026, 4, 12) / 1000)).toBe("May 2026");
  });

  it("says how long ago someone was seen, in the largest whole unit", () => {
    expect(lastSeen(null, now_s)).toBe("—");
    expect(lastSeen(now_s - 60, now_s)).toBe("today");
    expect(lastSeen(now_s + 2 * day_s, now_s)).toBe("today");
    expect(lastSeen(now_s - day_s, now_s)).toBe("yesterday");
    expect(lastSeen(now_s - 7 * day_s, now_s)).toBe("last week");
    expect(lastSeen(now_s - 65 * day_s, now_s)).toBe("2 months ago");
    expect(lastSeen(now_s - 800 * day_s, now_s)).toBe("2 years ago");
  });
});
