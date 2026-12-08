import { describe, expect, it } from "vitest";
import { history_length_max } from "../limits";
import type { Point } from "../schema";
import { at } from "./assert";
import { canRedo, canUndo, commit, redo, startHistory, undo } from "./history";
import { accessPointAt, edgeAt, nearestVertex, pieceAt, vertexAt } from "./hit";
import { canStackOn, effectiveSize, expandSelection, groupMembers, stackDepth } from "./stack";
import { emptyState } from "./state";
import { piece, rect, seedState, stateWith } from "./test-helpers";
import { type BattlefieldError, type Problem, validateState } from "./validate";

function codes(problems: Problem[]): Problem["code"][] {
  return problems.map((problem) => problem.code);
}

describe("validateState", () => {
  it("accepts the seed map", () => {
    expect(validateState(seedState())).toEqual([]);
  });

  const cases: [BattlefieldError | "OutsideBattlefield", () => ReturnType<typeof stateWith>][] = [
    ["SideOutOfRange", () => stateWith([], 0, 3600)],
    ["SideOutOfRange", () => stateWith([], 5400, 9000)],
    [
      "TooManyTerrain",
      () => stateWith(Array.from({ length: 65 }, (_, id) => piece(id, rect(0, 0, 9, 9)))),
    ],
    [
      "TooManyVertices",
      () => {
        const circle = Array.from({ length: 17 }, (_, k) => ({
          x: Math.round(2000 + 1000 * Math.sin((2 * Math.PI * k) / 17)),
          y: Math.round(2000 - 1000 * Math.cos((2 * Math.PI * k) / 17)),
        }));
        return stateWith([piece(0, circle)]);
      },
    ],
    ["CoordinateOutOfRange", () => stateWith([piece(0, rect(0, 0, 16000, 100))], 8192, 8192)],
    [
      "NotConvex",
      () => stateWith([piece(0, [{ x: 0, y: 0 }, { x: 5, y: 0 }, ...rect(0, 0, 10, 10).slice(1)])]),
    ],
    ["WrongWinding", () => stateWith([piece(0, [...rect(0, 0, 10, 10)].reverse())])],
    [
      "TooManyAccessPoints",
      () => {
        const access = Array.from({ length: 5 }, (_, k) => ({
          a: { x: 10 * k, y: 0 },
          b: { x: 10 * k + 5, y: 0 },
        }));
        return stateWith([piece(0, rect(0, 0, 100, 100), { access_points: access })]);
      },
    ],
    [
      "AccessPointOffEdge",
      () =>
        stateWith([
          piece(0, rect(0, 0, 100, 100), {
            access_points: [{ a: { x: 50, y: 50 }, b: { x: 60, y: 60 } }],
          }),
        ]),
    ],
    ["UnknownParent", () => stateWith([piece(0, rect(0, 0, 9, 9), { on: 7 })])],
    [
      "StackTooDeep",
      () =>
        stateWith([piece(0, rect(0, 0, 9, 9), { on: 1 }), piece(1, rect(0, 0, 9, 9), { on: 0 })]),
    ],
    [
      "EffectiveSizeTooLarge",
      () =>
        stateWith([
          piece(0, rect(0, 0, 9, 9), { size: 200 }),
          piece(1, rect(0, 0, 8, 8), { size: 56, on: 0 }),
        ]),
    ],
    ["GrassSize", () => stateWith([piece(0, rect(0, 0, 9, 9), { kind: "grass", size: 3 })])],
    ["OutsideBattlefield", () => stateWith([piece(0, rect(-5, 0, 9, 9))])],
  ];

  for (const [code, build] of cases) {
    it(`raises ${code}`, () => {
      expect(codes(validateState(build()))).toContain(code);
    });
  }

  it("reports every problem, with the piece", () => {
    const state = stateWith([
      piece(0, [...rect(0, 0, 10, 10)].reverse()),
      piece(1, rect(0, 0, 10, 10), { kind: "grass", size: 4 }),
    ]);
    expect(validateState(state).map((p) => [p.code, p.piece])).toEqual([
      ["WrongWinding", 0],
      ["GrassSize", 1],
    ]);
  });

  it("accepts a four-deep stack of effective size 255", () => {
    const state = stateWith([
      piece(0, rect(0, 0, 90, 90), { size: 100 }),
      piece(1, rect(0, 0, 80, 80), { size: 100, on: 0 }),
      piece(2, rect(0, 0, 70, 70), { size: 50, on: 1 }),
      piece(3, rect(0, 0, 60, 60), { size: 5, on: 2 }),
    ]);
    expect(validateState(state)).toEqual([]);
  });
});

describe("stack", () => {
  it("measures depth and effective size", () => {
    const state = seedState();
    expect(stackDepth(state, 0)).toBe(1);
    expect(stackDepth(state, 2)).toBe(2);
    expect(effectiveSize(state, 2)).toBe(4);
  });

  it("finds group members and expands selections through groups and stacks", () => {
    const state = stateWith([
      piece(0, rect(0, 0, 90, 90), { group: 0 }),
      piece(1, rect(0, 0, 80, 80), { group: 0 }),
      piece(2, rect(0, 0, 70, 70), { on: 1 }),
      piece(3, rect(0, 0, 60, 60)),
    ]);
    expect(groupMembers(state, 0)).toEqual([0, 1]);
    expect(groupMembers(state, 3)).toEqual([3]);
    expect(expandSelection(state, [0])).toEqual([0, 1, 2]);
    expect(expandSelection(state, [3])).toEqual([3]);
  });

  it("answers canStackOn", () => {
    const state = seedState();
    expect(canStackOn(state, 0, 1)).toBe(true);
    expect(canStackOn(state, 0, null)).toBe(true);
    expect(canStackOn(state, 1, 2)).toBe(false);
    expect(canStackOn(state, 1, 1)).toBe(false);
    expect(canStackOn(state, 1, 9)).toBe(false);
  });
});

describe("history", () => {
  const states = Array.from({ length: 105 }, (_, k) => emptyState(`s${k}`, 100, 100));

  it("undoes and redoes", () => {
    let history = startHistory(at(states, 0));
    expect(canUndo(history)).toBe(false);
    history = commit(history, at(states, 1));
    history = commit(history, at(states, 2));
    history = undo(history);
    expect(history.present.name).toBe("s1");
    expect(canRedo(history)).toBe(true);
    history = redo(history);
    expect(history.present.name).toBe("s2");
    expect(redo(history)).toBe(history);
  });

  it("a commit clears the redo steps", () => {
    let history = commit(startHistory(at(states, 0)), at(states, 1));
    history = undo(history);
    history = commit(history, at(states, 2));
    expect(canRedo(history)).toBe(false);
  });

  it("keeps 100 steps after 101 commits, dropping the oldest", () => {
    let history = startHistory(at(states, 0));
    for (let k = 1; k <= history_length_max + 1; k += 1) history = commit(history, at(states, k));
    expect(history.past).toHaveLength(history_length_max);
    expect(history.past[0]?.name).toBe("s1");
    expect(history.present.name).toBe("s101");
  });
});

describe("hit testing", () => {
  it("returns the stacked child over its parent, and later over earlier at equal size", () => {
    const state = seedState();
    expect(pieceAt(state, { x: 1000, y: 800 })).toBe(2);
    expect(pieceAt(state, { x: 700, y: 700 })).toBe(1);
    expect(pieceAt(state, { x: 5000, y: 3000 })).toBeNull();
    const same = stateWith([piece(0, rect(0, 0, 100, 100)), piece(1, rect(50, 50, 150, 150))]);
    expect(pieceAt(same, { x: 75, y: 75 })).toBe(1);
  });

  it("finds a piece loaded with the wrong winding", () => {
    const state = stateWith([piece(0, [...rect(0, 0, 100, 100)].reverse())]);
    expect(pieceAt(state, { x: 50, y: 50 })).toBe(0);
  });

  it("finds the nearest vertex, edge and access point within a radius", () => {
    const platform = at(seedState().pieces, 1);
    expect(vertexAt(platform, { x: 610, y: 590 }, 20)).toBe(0);
    expect(vertexAt(platform, { x: 700, y: 700 }, 20)).toBeNull();
    expect(edgeAt(platform, { x: 1000, y: 610 }, 20)).toBe(0);
    expect(edgeAt(platform, { x: 1000, y: 1000 }, 20)).toBeNull();
    expect(accessPointAt(platform, { x: 610, y: 1000 }, 20)).toBe(0);
    expect(accessPointAt(platform, { x: 1000, y: 1000 }, 20)).toBeNull();
  });

  it("finds the nearest neighbour vertex, honouring exclusions", () => {
    const state = seedState();
    const near: Point = { x: 2410, y: 1490 };
    expect(nearestVertex(state, near, 50, [])).toEqual({ x: 2400, y: 1500 });
    expect(nearestVertex(state, near, 50, [0])).toBeNull();
    expect(nearestVertex(state, near, 5, [])).toBeNull();
  });
});
