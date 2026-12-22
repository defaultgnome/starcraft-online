import { describe, expect, test, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { GameView, Move } from "../../gen/engine";
import { judgedEnd, measureOf, previewOf, shadingOf, shownShading, sightOf } from "./board-queries";
import { grownShading } from "./shading-mask";
import { unitAt } from "./test-units";

const view = {
  units: [unitAt(1, [[0, 0]]), unitAt(2, [[0, 0]]), unitAt(3, [[0, 0]])],
} as unknown as GameView;
const move: Move = {
  // A Charge: its Followers are the engine's to place.
  kind: "charge",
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
  expect(
    shadingOf(null, view, {
      unit: 1,
      leader: 0,
      distance: null,
      facing: null,
      ability: null,
      close_ranks: false,
      charge_targets: [],
    }).kind,
  ).toBe("waiting");
  expect(shadingOf({} as Engine, view, null).kind).toBe("waiting");
  expect(previewOf(null, view, move).kind).toBe("waiting");
  expect(sightOf(null, view, 1).kind).toBe("waiting");
});

const legal = { problem: null, path: [], length: 3 };
const previewing = (answer: object) => {
  const previewMove = vi.fn(() => ({ ok: answer }));
  return { engine: { previewMove } as unknown as Engine, previewMove };
};

test("a legal move gets followers, and the Models with no place are lost", () => {
  const { engine } = previewing({ check: legal, spots, followers_check: null });
  const preview = previewOf(engine, view, move);
  expect(preview).toMatchObject({ kind: "ok", value: { followers: spots, lost: [2] } });
});

test("an illegal move has no followers", () => {
  const check = { problem: "too_far", path: [], length: 900 };
  const { engine } = previewing({ check, spots: [], followers_check: null });
  const preview = previewOf(engine, view, move);
  expect(preview).toMatchObject({ kind: "ok", value: { check, followers: [], lost: [] } });
});

describe("hand-placed followers (R-001)", () => {
  const placed = [{ model: 2, at: { x: 9, y: 9 } }];
  const everyone = [
    { x: 2, y: 2 },
    { x: 9, y: 9 },
  ];
  const engineWith = (problem: "end_illegal" | null) =>
    previewing({ check: legal, spots, followers_check: { problem } });

  test("a Charge's hands out of priority stay put and name who could stand closer (R-218)", () => {
    const followers_check = {
      problem: "charge_priority",
      out_of_coherency: [],
      out_of_priority: [2],
    };
    const { engine } = previewing({ check: legal, spots, followers_check });
    expect(previewOf(engine, view, move, placed)).toMatchObject({
      kind: "ok",
      value: { lost: [], manual: everyone, hand_problem: "charge_priority", out_of_priority: [2] },
    });
  });

  test("a legal hand placement saves the lost Model and puts every follower", () => {
    const { engine, previewMove } = engineWith(null);
    const preview = previewOf(engine, view, move, placed);
    expect(previewMove).toHaveBeenCalledWith(view, move, placed, undefined);
    expect(preview).toMatchObject({
      kind: "ok",
      value: { lost: [], manual: everyone, manual_facings: [4, 4], hand_problem: null },
    });
  });

  test("a Model turned by hand sends its own facing beside its spot (R-192)", () => {
    const { engine, previewMove } = engineWith(null);
    const turned = [{ model: 2, at: { x: 9, y: 9 }, facing: 20 }];
    const preview = previewOf(engine, view, move, turned);
    expect(previewMove).toHaveBeenCalledWith(view, move, turned, undefined);
    expect(preview).toMatchObject({ kind: "ok", value: { manual_facings: [4, 20] } });
  });

  test("an illegal one leaves the Model lost and says why", () => {
    const { engine } = engineWith("end_illegal");
    expect(previewOf(engine, view, move, placed)).toMatchObject({
      kind: "ok",
      value: { lost: [2], manual: [], hand_problem: "end_illegal" },
    });
  });

  test("a placement the engine did not check leaves the lost Model lost", () => {
    const { engine } = previewing({ check: legal, spots, followers_check: null });
    const preview = previewOf(engine, view, move, [{ model: 1, at: { x: 5, y: 5 } }]);
    expect(preview).toMatchObject({ kind: "ok", value: { lost: [2], manual: [] } });
  });
});

test("a move's Followers stand where they are: out of Coherency is lost on Confirm (#79)", () => {
  const followers_check = { problem: "not_in_coherency", out_of_coherency: [2] };
  const { engine } = previewing({ check: legal, spots, followers_check });
  const placed = [
    { model: 1, at: { x: 2, y: 2 } },
    { model: 2, at: { x: 900, y: 9 } },
  ];
  const preview = previewOf(engine, view, { ...move, kind: "move" }, placed);
  expect(preview).toMatchObject({
    kind: "ok",
    value: {
      lost: [2],
      hand_problem: null,
      followers: [
        { model: 1, at: { x: 2, y: 2 }, in_coherency: true },
        { model: 2, at: { x: 900, y: 9 }, in_coherency: false },
      ],
    },
  });
});

test("an ability's move puts its Followers where placed, the engine's spots for the rest", () => {
  const moved: Move = { ...move, kind: "move", ability: "blink" };
  const all = [spots[0], { model: 2, at: { x: 3, y: 3 }, in_coherency: true, facing: 4 }];
  const placed = [{ model: 2, at: { x: 9, y: 9 } }];
  const check = (problem: string | null) => {
    const followers_check = { problem, out_of_coherency: [] };
    return previewing({ check: legal, spots: all, followers_check }).engine;
  };
  expect(previewOf(check(null), view, moved, placed)).toMatchObject({
    kind: "ok",
    value: {
      manual: [
        { x: 2, y: 2 },
        { x: 9, y: 9 },
      ],
      hand_problem: null,
    },
  });
  expect(previewOf(check("not_in_coherency"), view, moved, placed)).toMatchObject({
    kind: "ok",
    value: { manual: [], hand_problem: "not_in_coherency" },
  });
});

test("an end the engine snaps is the one used, and an illegal one is not legal (#79)", () => {
  const snapped = { x: 7, y: 8 };
  const found = previewing({ check: legal, spots: [], followers_check: null, snapped });
  expect(judgedEnd(found.engine, view, move)).toEqual({ to: snapped, legal: true });
  const check = { problem: "blocked", path: [], length: 0 };
  const refused = previewing({ check, spots: [], followers_check: null, snapped: null });
  expect(judgedEnd(refused.engine, view, move)).toEqual({ to: move.to, legal: false });
});

test("sight is the engine's answer for every other Unit on the board", () => {
  const targets = [
    { unit: 1, seen: [[0]] },
    { unit: 3, seen: [[0]] },
  ];
  const visibleModelsAll = vi.fn(() => ({ ok: targets }));
  const engine = { visibleModelsAll } as unknown as Engine;
  expect(sightOf(engine, view, 2)).toEqual({ kind: "ok", value: { observer: 2, targets } });
  expect(visibleModelsAll).toHaveBeenCalledWith(view, 2);
});

test("a failure carries the engine's words", () => {
  const visibleModelsAll = () => ({ failure: "No." });
  const sight = sightOf({ visibleModelsAll } as unknown as Engine, view, 1);
  expect(sight).toEqual({ kind: "failed", message: "No." });
  const engine = { measure: () => ({ failure: "No." }) } as unknown as Engine;
  expect(measureOf(engine, view, 1, 2)).toEqual({ kind: "failed", message: "No." });
});

test.each(["end_illegal", "too_far", "no_way"])(
  "a snapped answer says why the asked end is refused: %s (#89)",
  (problem) => {
    const answer = { check: legal, spots, followers_check: null, snapped: { x: 7, y: 8 } };
    const engine = {
      previewMove: () => ({ ok: answer }),
      checkMove: () => ({ ok: { problem, path: [], length: 9 } }),
    } as unknown as Engine;
    expect(previewOf(engine, view, move)).toMatchObject({
      kind: "ok",
      value: { check: { problem, length: 9 }, held: true, followers: [], lost: [] },
    });
  },
);

test("a summon's shading is grown by the summoned Unit's Base (#89)", () => {
  const found = { first: { x: 500, y: 500 }, step: 25, columns: 1, rows: 1, cells: "#" };
  const base = { circle: { radius: 160 } };
  const engine = { moveReach: () => ({ ok: { ...found, base } }) } as unknown as Engine;
  const reach = {
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    close_ranks: false,
    charge_targets: [],
  };
  const answer = shadingOf(engine, view, { ...reach, ability: "holo_decoy" });
  expect(answer).toEqual({ kind: "ok", value: grownShading({ ...found, base }, base, 0) });
});

test("spots are drawn grown by the Base that lands there, and as they are for a blast", () => {
  const grid = { first: { x: 500, y: 500 }, step: 25, columns: 1, rows: 1, cells: "#" };
  const found = { kind: "ok" as const, value: { ...grid, base: null } };
  const base = { circle: { radius: 160 } };
  expect(shownShading(found, base, 3)).toEqual({
    kind: "ok",
    value: grownShading(found.value, base, 3),
  });
  expect(shownShading(found, null, 0)).toBe(found);
  expect(shownShading({ kind: "waiting" }, base, 0)).toEqual({ kind: "waiting" });
});

test("a Deploy keeps the engine's spots under the hands, as a Charge does", () => {
  const deploy = { via: { entry_edge: {} }, from: { x: 0, y: -50 } } as const;
  const checked = { problem: null, out_of_coherency: [2] };
  const { engine, previewMove } = previewing({ check: legal, spots, followers_check: checked });
  const walk: Move = { ...move, kind: "move" };
  const placed = [{ model: 2, at: { x: 9, y: 9 } }];
  const preview = previewOf(engine, view, walk, placed, deploy);
  expect(previewMove).toHaveBeenCalledWith(view, walk, placed, deploy);
  expect(preview).toMatchObject({ kind: "ok", value: { lost: [], hand_problem: null } });
  // A Move's Followers stand where they are put: the ones out of Coherency are lost.
  const stood = previewOf(engine, view, walk, placed);
  expect(stood).toMatchObject({ kind: "ok", value: { lost: [2] } });
});
