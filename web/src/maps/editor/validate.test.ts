import { describe, expect, it } from "vitest";
import type { BattlefieldFault, BattlefieldProblem } from "../../gen/engine";
import { history_length_max } from "../limits";
import type { Point } from "../schema";
import { at } from "./assert";
import { canRedo, canUndo, commit, redo, startHistory, undo } from "./history";
import { accessPointAt, edgeAt, nearestVertex, pieceAt, vertexAt } from "./hit";
import { canStackOn, effectiveSize, expandSelection, groupMembers, stackDepth } from "./stack";
import { emptyState } from "./state";
import { piece, rect, seedState, stateWith } from "./test-helpers";
import { type Problem, validateState } from "./validate";

describe("validateState", () => {
  it("has nothing to say about a map the engine passes", () => {
    expect(validateState(seedState(), [])).toEqual([]);
  });

  it("words the engine's problems, the battlefield's first, then each piece's", () => {
    const state = stateWith([piece(7, rect(0, 0, 9, 9)), piece(9, rect(0, 0, 9, 9))]);
    const found: BattlefieldProblem[] = [
      { fault: "side_out_of_range", piece: null, access_point: null },
      { fault: "access_point_off_edge", piece: 1, access_point: 2 },
      { fault: "coordinate_out_of_range", piece: 1, access_point: 0 },
      { fault: "stack_too_deep", piece: 0, access_point: null },
    ];
    expect(validateState(state, found)).toEqual([
      { code: "SideOutOfRange", piece: null, message: "Sides run from 1 to 8192" },
      { code: "StackTooDeep", piece: 7, message: "Piece 0: stacks hold at most 4 pieces" },
      {
        code: "AccessPointOffEdge",
        piece: 9,
        message: "Piece 1: access point 2 is not on one edge",
      },
      {
        code: "CoordinateOutOfRange",
        piece: 9,
        message: "Piece 1: access point 0 is too far out",
      },
    ]);
  });

  it("adds the editor's own check after the outline's, unless a corner is too far", () => {
    const state = stateWith([piece(0, rect(-5, 0, 9, 9), { kind: "grass", size: 3 })]);
    const found = (fault: BattlefieldFault): BattlefieldProblem[] => [
      { fault: "grass_size", piece: 0, access_point: null },
      { fault, piece: 0, access_point: null },
    ];
    expect(codes(validateState(state, found("not_convex")))).toEqual([
      "NotConvex",
      "OutsideBattlefield",
      "GrassSize",
    ]);
    expect(codes(validateState(state, found("coordinate_out_of_range")))).toEqual([
      "CoordinateOutOfRange",
      "GrassSize",
    ]);
    expect(validateState(state, [])).toEqual([
      { code: "OutsideBattlefield", piece: 0, message: "Piece 0: extends past the battlefield" },
    ]);
  });
});

function codes(problems: Problem[]): string[] {
  return problems.map((problem) => problem.code);
}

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
