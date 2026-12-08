import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import { turnGain } from "./turn-sound";

describe("turnGain", () => {
  it("follows the master and game volumes, and the setting", () => {
    const audio = { ...settings_default.audio, master_percent: 50, game_percent: 50 };
    const full = { ...audio, master_percent: 100, game_percent: 100 };
    expect(turnGain(audio, true)).toBeCloseTo(turnGain(full, true) / 4);
    expect(turnGain(full, false)).toBe(0);
  });
});
