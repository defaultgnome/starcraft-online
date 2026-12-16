import { expect, test } from "vitest";
import type { MovePreview } from "./board-state";
import type { BoardPalette } from "./board-palette";
import { drawPreview, refusedOf } from "./draw-overlays";
import { unitAt } from "./test-units";

test("a refused placement is red only on the Models that were moved (#89)", () => {
  const unit = unitAt(1, [
    [0, 0],
    [100, 0],
    [200, 0],
  ]);
  const held = { model: 1, at: { x: 500, y: 500 } };
  const placed = [held, { model: 2, at: { x: 200, y: 0 } }];
  const preview = { manual: [], placed } as unknown as MovePreview;
  expect(refusedOf(unit, preview)).toEqual([held]);
  expect(refusedOf(unit, { ...preview, manual: [held.at] })).toEqual([]);
});

test("a summon's ghost has the summoned Unit's Base (#89)", () => {
  const radii: number[] = [];
  const calls = {
    get: (_: object, key: string) =>
      key === "arc" || key === "ellipse"
        ? (_x: number, _y: number, radius: number) => void radii.push(radius)
        : () => undefined,
    set: () => true,
  };
  const ctx = new Proxy({}, calls) as CanvasRenderingContext2D;
  const camera = { scale: 1, offset_x: 0, offset_y: 0 };
  const move = { unit: 1, leader: 0, to: { x: 300, y: 0 }, facing: null };
  const check = { problem: null, path: [], length: 0 };
  const rest = { followers: [], lost: [], placed: [], manual: [] };
  const preview = { move, check, ...rest, summoned: { circle: { radius: 63 } } };
  drawPreview(ctx, camera, {} as BoardPalette, unitAt(1, [[0, 0]]), preview as never);
  expect(radii).toContain(63);
  expect(radii).not.toContain(50);
});
