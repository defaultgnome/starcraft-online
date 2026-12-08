import { describe, expect, it } from "vitest";
import { fitViewport, pan, toScreen, toWorld, visibleGridStep, zoomAt } from "./viewport";

describe("viewport", () => {
  it("fits the battlefield centred with the margin", () => {
    const view = fitViewport(5400, 3600, 1000, 800, 20);
    expect(view.scale).toBeCloseTo(960 / 5400);
    const top_left = toScreen(view, { x: 0, y: 0 });
    const bottom_right = toScreen(view, { x: 5400, y: 3600 });
    expect(top_left.x).toBeCloseTo(20);
    expect(1000 - bottom_right.x).toBeCloseTo(20);
    expect(top_left.y).toBeCloseTo(800 - bottom_right.y);
  });

  it("round-trips screen and world", () => {
    const view = fitViewport(3600, 3600, 640, 480, 10);
    const screen = toScreen(view, { x: 1234, y: 2345 });
    const back = toWorld(view, screen.x, screen.y);
    expect(back.x).toBeCloseTo(1234);
    expect(back.y).toBeCloseTo(2345);
  });

  it("zooms about the cursor and clamps", () => {
    const view = fitViewport(5400, 3600, 1000, 800, 20);
    const before = toWorld(view, 300, 200);
    const zoomed = zoomAt(view, 300, 200, 2);
    expect(zoomed.scale).toBeCloseTo(view.scale * 2);
    const after = toWorld(zoomed, 300, 200);
    expect(after.x).toBeCloseTo(before.x);
    expect(after.y).toBeCloseTo(before.y);
    expect(zoomAt(view, 0, 0, 1e9).scale).toBeLessThan(1e9);
    expect(zoomAt(view, 0, 0, 1e-9).scale).toBeGreaterThan(0);
  });

  it("pans in pixels", () => {
    const view = { scale: 0.1, offset_x: 5, offset_y: 6 };
    expect(pan(view, 10, -4)).toEqual({ scale: 0.1, offset_x: 15, offset_y: 2 });
  });
});

describe("visible grid step", () => {
  it("draws the chosen step while its lines are apart", () => {
    expect(visibleGridStep(25, 0.16)).toBe(25);
    expect(visibleGridStep(50, 0.16)).toBe(50);
    expect(visibleGridStep(100, 0.16)).toBe(100);
  });

  it("keeps a quarter inch at the fit of a 54 x 36 map on a small laptop", () => {
    expect(visibleGridStep(25, 0.12)).toBe(25);
    expect(visibleGridStep(25, 0.09)).toBe(25);
  });

  it("refuses a step that could never grow", () => {
    expect(() => visibleGridStep(0, 0.1)).toThrow();
  });

  it("doubles a crowded step and drops the grid past an inch", () => {
    expect(visibleGridStep(25, 0.06)).toBe(50);
    expect(visibleGridStep(25, 0.03)).toBe(100);
    expect(visibleGridStep(25, 0.01)).toBeNull();
    expect(visibleGridStep(100, 0.01)).toBeNull();
  });
});
