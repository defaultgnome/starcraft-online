import { expect, test } from "vitest";
import type { MovePreview } from "./board-state";
import { refusedOf } from "./draw-overlays";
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
