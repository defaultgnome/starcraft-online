import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import type { GameView } from "../../gen/engine";
import { glidedPosition, glideMs, glideRunning } from "./glide";
import { unitAt } from "./test-units";

const from = {
  units: [unitAt(1, [[0, 0]]), unitAt(2, [[0, 0]], { deployed: false })],
} as unknown as GameView;
const glide = { from, started_ms: 1000, duration_ms: 300 };
const to = { x: 300, y: 600 };

describe("glide", () => {
  it("takes the game speed, and no time with reduced motion", () => {
    expect(glideMs(settings_default)).toBe(300);
    const video = { ...settings_default.video, game_speed_percent: 150 };
    expect(glideMs({ ...settings_default, video })).toBe(200);
    expect(glideMs({ ...settings_default, reduced_motion: true })).toBe(0);
  });

  it("moves a Model from where it stood to where it is", () => {
    expect(glidedPosition(glide, 1, 0, to, 1000)).toEqual({ x: 0, y: 0 });
    expect(glidedPosition(glide, 1, 0, to, 1100)).toEqual({ x: 100, y: 200 });
    expect(glidedPosition(glide, 1, 0, to, 1300)).toEqual(to);
  });

  it("leaves alone a Model that was not on the board", () => {
    expect(glidedPosition(glide, 1, 1, to, 1100)).toEqual(to);
    expect(glidedPosition(glide, 2, 0, to, 1100)).toEqual(to);
    expect(glidedPosition(glide, 3, 0, to, 1100)).toEqual(to);
    expect(glidedPosition(null, 1, 0, to, 1100)).toEqual(to);
  });

  it("runs until its time is up", () => {
    expect(glideRunning(glide, 1299)).toBe(true);
    expect(glideRunning(glide, 1300)).toBe(false);
    expect(glideRunning(null, 0)).toBe(false);
  });
});
