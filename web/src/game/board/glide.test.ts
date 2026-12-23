import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import type { Event, GameView, Model } from "../../gen/engine";
import { glidedPosition, glideMs, glideRunning, pairedModels } from "./glide";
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

  it("holds survivors still after casualties, each removal counted after the ones before", () => {
    const at = (...xs: number[]) =>
      unitAt(
        1,
        xs.map((x): [number, number] => [x, 0]),
      );
    const before = { units: [at(0, 100, 200, 300)] } as unknown as GameView;
    const removed: Event = { model_removed: { unit: 1, model: 0 } };
    const second: Event = { model_removed: { unit: 1, model: 1 } };
    const after = { units: [at(100, 350)] } as unknown as GameView;
    const paired = pairedModels(before, after, [removed, second]);
    const held = { from: paired, started_ms: 1000, duration_ms: 300 };
    expect(glidedPosition(held, 1, 0, { x: 100, y: 0 }, 1100)).toEqual({ x: 100, y: 0 });
    // The second survivor also moved, from 300.
    expect(glidedPosition(held, 1, 1, { x: 360, y: 0 }, 1100)).toEqual({ x: 320, y: 0 });
  });

  it("holds the later Models still when one returns in before them", () => {
    const before = {
      units: [
        unitAt(1, [
          [0, 0],
          [200, 0],
        ]),
      ],
    } as unknown as GameView;
    const after = {
      units: [
        unitAt(1, [
          [0, 0],
          [90, 0],
          [200, 0],
        ]),
      ],
    } as unknown as GameView;
    const model = unitAt(1, [[90, 0]]).models[0] as Model;
    const paired = pairedModels(before, after, [{ model_returned: { unit: 1, model } }]);
    const xs = paired.units[0]?.models.map((one) => one.position.x);
    expect(xs).toEqual([0, 90, 200]);
  });

  it("runs until its time is up", () => {
    expect(glideRunning(glide, 1299)).toBe(true);
    expect(glideRunning(glide, 1300)).toBe(false);
    expect(glideRunning(null, 0)).toBe(false);
  });
});
