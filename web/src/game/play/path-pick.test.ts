import { createRoot, flush } from "solid-js";
import { expect, test, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { GameView } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { unitAt } from "../board/test-units";
import { previewOf } from "./path-answer";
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
    unitOf: () => unit,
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

test("a drag into terrain stays under the pointer, and snaps out on release (#89)", () => {
  const stage = vi.fn();
  const snapped = { x: 300, y: 300 };
  const engine = {
    previewMove: () => ({ ok: { check: { problem: null }, snapped } }),
    checkMove: () => ({ ok: { problem: "end_illegal" } }),
    followerReach: () => ({
      ok: { first: { x: 350, y: 350 }, step: 10, columns: 1, rows: 1, cells: "#" },
    }),
  } as unknown as Engine;
  const board = {
    setDraft: vi.fn(),
    setPlaced: vi.fn(),
    setReach: vi.fn(),
    setFollowerAim: vi.fn(),
    unitOf: () => unit,
  };
  const path = createRoot(() =>
    createPathPick({
      view: () => view,
      engine: () => engine,
      board: board as unknown as BoardModel,
      stage,
    }),
  );
  const to = { x: 400, y: 400 };

  path.start(5, "move", 0);
  path.drag({ phase: "move", unit: 5, leading_model: 0, to });
  expect(stage.mock.lastCall?.[0]).toMatchObject({ to });
  path.drag({ phase: "end", unit: 5, leading_model: 0, to });
  expect(stage.mock.lastCall?.[0]).toMatchObject({ to: snapped });
  // A Follower too.
  path.drag({ phase: "move", unit: 5, leading_model: 1, to });
  expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: to }]);
  path.drag({ phase: "end", unit: 5, leading_model: 1, to });
  expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: { x: 350, y: 350 } }]);
});

test("a blind Charge is not ready while its end is held in terrain (#89)", () => {
  const to = { x: 400, y: 400 };
  const staged = { kind: "charge_move", unit: 5, leader: 0, to } as const;
  const answered = (held: boolean) => {
    const check = { problem: "end_illegal", path: [], length: 0 };
    const value = { move: staged, check, held, lost: [], hand_problem: null, reach: null };
    return { preview: () => ({ kind: "ok", value }) } as unknown as BoardModel;
  };
  expect(previewOf(staged, answered(true), true).ready).toBe(false);
  expect(previewOf(staged, answered(false), true).ready).toBe(true);
});

test("a Charge whose hands leave a closer spot free cannot be sent (R-218)", () => {
  const to = { x: 400, y: 400 };
  const staged = { kind: "charge_move", unit: 5, leader: 0, to } as const;
  const check = { problem: null, path: [], length: 0 };
  const hand_problem = "charge_priority";
  const value = { move: staged, check, held: false, lost: [], hand_problem, reach: null };
  const board = { preview: () => ({ kind: "ok", value }) } as unknown as BoardModel;
  expect(previewOf(staged, board, false)).toMatchObject({ ready: false, bad: true });
});
