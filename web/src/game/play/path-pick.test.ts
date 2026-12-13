import { createRoot, flush } from "solid-js";
import { expect, test, vi } from "vitest";
import type { GameView } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { unitAt } from "../board/test-units";
import { createPathPick } from "./path-pick";

const unit = unitAt(5, [
  [100, 100],
  [200, 100],
]);
const view = { units: [unit], map: { width: 1000, height: 1000 } } as unknown as GameView;

test("a drag stages the path, a follower is put by hand, and drop clears it", () => {
  const stage = vi.fn();
  const board = {
    setDraft: vi.fn(),
    setPlaced: vi.fn(),
    setReach: vi.fn(),
    setFollowerAim: vi.fn(),
  };
  const path = createRoot(() =>
    createPathPick({
      view: () => view,
      engine: () => null,
      board: board as unknown as BoardModel,
      stage,
    }),
  );
  const drag = (leading_model: number, x: number, y: number) =>
    path.drag({ phase: "end", unit: 5, leading_model, to: { x, y } });

  path.start(5, "move", 0);
  drag(0, 400, 400);
  flush();
  expect(stage).toHaveBeenLastCalledWith({
    kind: "move",
    unit: 5,
    leader: 0,
    to: { x: 400, y: 400 },
  });
  drag(1, 450, 420);
  flush();
  expect(path.handed()).toBe(1);
  expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: { x: 450, y: 420 } }]);
  expect(path.rekind(5, "run")).toBe(true);
  expect(stage.mock.lastCall?.[0]).toMatchObject({ kind: "run", to: { x: 400, y: 400 } });
  path.reset();
  flush();
  expect(path.handed()).toBe(0);
  path.drop();
  flush();
  expect(path.open()).toBeNull();
  expect(path.tapEnd({ x: 1, y: 1 })).toBe(false);
});
