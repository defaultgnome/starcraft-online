import { describe, expect, it } from "vitest";
import { fitViewport, pan, toScreen, toWorld, zoomAt } from "./viewport";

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
