import { describe, expect, test, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { GameView, Move } from "../../gen/engine";
import { measureOf, previewOf, shadingOf, sightOf } from "./board-queries";
import { unitAt } from "./test-units";

const view = {
  units: [unitAt(1, [[0, 0]]), unitAt(2, [[0, 0]]), unitAt(3, [[0, 0]])],
} as unknown as GameView;
const move: Move = {
  unit: 1,
  leader: 0,
  to: { x: 1, y: 1 },
  waypoints: null,
  distance: null,
  charge_targets: [],
  ability: null,
  facing: null,
};
const spots = [
  { model: 1, at: { x: 2, y: 2 }, in_coherency: true, facing: 4 },
  { model: 2, at: null, in_coherency: false, facing: 4 },
];

test("without an engine or a question, the answer is waiting", () => {
  expect(shadingOf(null, view, { unit: 1, leader: 0, distance: null, facing: null }).kind).toBe(
    "waiting",
  );
  expect(shadingOf({} as Engine, view, null).kind).toBe("waiting");
  expect(previewOf(null, view, move).kind).toBe("waiting");
  expect(sightOf(null, view, 1).kind).toBe("waiting");
});

test("a legal move gets followers, and the Models with no place are lost", () => {
  const engine = {
    checkMove: () => ({ ok: { problem: null, path: [], length: 3 } }),
    placeFollowers: () => ({ ok: spots }),
  } as unknown as Engine;
  const preview = previewOf(engine, view, move);
  expect(preview).toMatchObject({ kind: "ok", value: { followers: spots, lost: [2] } });
});

test("an illegal move asks for no followers", () => {
  const placeFollowers = vi.fn();
  const engine = {
    checkMove: () => ({ ok: { problem: "too_far", path: [], length: 900 } }),
    placeFollowers,
  } as unknown as Engine;
  const preview = previewOf(engine, view, move);
  expect(preview).toMatchObject({ kind: "ok", value: { followers: [], lost: [] } });
  expect(placeFollowers).not.toHaveBeenCalled();
});

describe("hand-placed followers (R-001)", () => {
  const placed = [{ model: 2, at: { x: 9, y: 9 } }];
  const everyone = [
    { x: 2, y: 2 },
    { x: 9, y: 9 },
  ];
  const engineWith = (problem: "end_illegal" | null) => {
    const checkFollowers = vi.fn(() => ({ ok: { problem } }));
    const engine = {
      checkMove: () => ({ ok: { problem: null, path: [], length: 3 } }),
      placeFollowers: () => ({ ok: spots }),
      checkFollowers,
    } as unknown as Engine;
    return { engine, checkFollowers };
  };

  test("a legal hand placement saves the lost Model and sends every follower's spot", () => {
    const { engine, checkFollowers } = engineWith(null);
    const preview = previewOf(engine, view, move, placed);
    expect(checkFollowers).toHaveBeenCalledWith(view, move, everyone, [4, 4]);
    expect(preview).toMatchObject({
      kind: "ok",
      value: { lost: [], manual: everyone, manual_facings: [4, 4], hand_problem: null },
    });
  });

  test("a Model turned by hand sends its own facing beside its spot (R-192)", () => {
    const { engine, checkFollowers } = engineWith(null);
    const turned = [{ model: 2, at: { x: 9, y: 9 }, facing: 20 }];
    const preview = previewOf(engine, view, move, turned);
    expect(checkFollowers).toHaveBeenCalledWith(view, move, everyone, [4, 20]);
    expect(preview).toMatchObject({ kind: "ok", value: { manual_facings: [4, 20] } });
  });

  test("an illegal one leaves the Model lost and says why", () => {
    const { engine } = engineWith("end_illegal");
    expect(previewOf(engine, view, move, placed)).toMatchObject({
      kind: "ok",
      value: { lost: [2], manual: [], hand_problem: "end_illegal" },
    });
  });

  test("nothing is asked until every lost Model is placed", () => {
    const { engine, checkFollowers } = engineWith(null);
    const preview = previewOf(engine, view, move, [{ model: 1, at: { x: 5, y: 5 } }]);
    expect(checkFollowers).not.toHaveBeenCalled();
    expect(preview).toMatchObject({ kind: "ok", value: { lost: [2], manual: [] } });
  });
});

test("sight asks about every other Unit on the board", () => {
  const engine = { visibleModels: () => ({ ok: [[0]] }) } as unknown as Engine;
  expect(sightOf(engine, view, 2)).toEqual({
    kind: "ok",
    value: {
      observer: 2,
      targets: [
        { unit: 1, seen: [[0]] },
        { unit: 3, seen: [[0]] },
      ],
    },
  });
});

test("the first failure wins and carries the engine's words", () => {
  const visibleModels = vi.fn(() => ({ failure: "No." }));
  const sight = sightOf({ visibleModels } as unknown as Engine, view, 1);
  expect(sight).toEqual({ kind: "failed", message: "No." });
  expect(visibleModels).toHaveBeenCalledTimes(1);
  const engine = { measure: () => ({ failure: "No." }) } as unknown as Engine;
  expect(measureOf(engine, view, 1, 2)).toEqual({ kind: "failed", message: "No." });
});
