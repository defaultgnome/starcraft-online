/// <reference types="node" />
// The editor's checks over the real engine.wasm (`zig build` writes it): the engine's problems
// in the editor's words, on the maps the editing operations make.
import { readFile } from "node:fs/promises";
import { beforeAll, describe, expect, it } from "vitest";
import { type Engine, engineFrom } from "../../engine/engine";
import type { EngineExports } from "../../gen/engine";
import { battlefieldFrom } from "../preview/model";
import type { Point } from "../schema";
import { addPolygon, movePieces, rotatePieces } from "./ops";
import { type EditorState, piece_props_default } from "./state";
import { must, piece, rect, seedState, stateWith } from "./test-helpers";
import { type Problem, validateState } from "./validate";

let engine: Engine;
beforeAll(async () => {
  const bytes = await readFile(new URL("../../../../zig-out/bin/engine.wasm", import.meta.url));
  const { instance } = await WebAssembly.instantiate(bytes, {});
  engine = engineFrom(instance.exports as unknown as EngineExports);
});

function checked(state: EditorState): Problem[] {
  const result = engine.checkBattlefield(battlefieldFrom(state));
  if ("failure" in result) throw new Error(result.failure);
  return validateState(state, result.ok.problems);
}

const codes = (problems: Problem[]) => problems.map((problem) => problem.code);

describe("the editor's checks with the engine", () => {
  it("accept the seed map", () => {
    expect(checked(seedState())).toEqual([]);
  });

  const circle = Array.from({ length: 17 }, (_, k) => ({
    x: Math.round(2000 + 1000 * Math.sin((2 * Math.PI * k) / 17)),
    y: Math.round(2000 - 1000 * Math.cos((2 * Math.PI * k) / 17)),
  }));
  const five = Array.from({ length: 5 }, (_, k) => ({
    a: { x: 10 * k, y: 0 },
    b: { x: 10 * k + 5, y: 0 },
  }));
  const cases: [string, () => EditorState][] = [
    ["SideOutOfRange", () => stateWith([], 0, 3600)],
    ["SideOutOfRange", () => stateWith([], 5400, 9000)],
    [
      "TooManyTerrain",
      () => stateWith(Array.from({ length: 65 }, (_, id) => piece(id, rect(0, 0, 9, 9)))),
    ],
    ["TooManyVertices", () => stateWith([piece(0, circle)])],
    ["CoordinateOutOfRange", () => stateWith([piece(0, rect(0, 0, 16000, 100))], 8192, 8192)],
    [
      "NotConvex",
      () => stateWith([piece(0, [{ x: 0, y: 0 }, { x: 5, y: 0 }, ...rect(0, 0, 10, 10).slice(1)])]),
    ],
    ["WrongWinding", () => stateWith([piece(0, [...rect(0, 0, 10, 10)].reverse())])],
    [
      "TooManyAccessPoints",
      () => stateWith([piece(0, rect(0, 0, 100, 100), { access_points: five })]),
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
    it(`raise ${code}`, () => {
      expect(codes(checked(build()))).toContain(code);
    });
  }

  it("report every problem, with the piece and the editor's words", () => {
    const state = stateWith([
      piece(0, [...rect(0, 0, 10, 10)].reverse()),
      piece(1, rect(0, 0, 10, 10), { kind: "grass", size: 4 }),
    ]);
    expect(checked(state)).toEqual([
      { code: "WrongWinding", piece: 0, message: "Piece 0: corners must run clockwise on screen" },
      { code: "GrassSize", piece: 1, message: "Piece 1: grass is always size 2" },
    ]);
  });

  it("accept a four-deep stack of effective size 255", () => {
    const state = stateWith([
      piece(0, rect(0, 0, 90, 90), { size: 100 }),
      piece(1, rect(0, 0, 80, 80), { size: 100, on: 0 }),
      piece(2, rect(0, 0, 70, 70), { size: 50, on: 1 }),
      piece(3, rect(0, 0, 60, 60), { size: 5, on: 2 }),
    ]);
    expect(checked(state)).toEqual([]);
  });

  it("pass what the editing operations make", () => {
    const L: Point[] = [
      { x: 0, y: 0 },
      { x: 2000, y: 0 },
      { x: 2000, y: 1000 },
      { x: 1000, y: 1000 },
      { x: 1000, y: 3000 },
      { x: 0, y: 3000 },
    ];
    expect(checked(must(addPolygon(stateWith([]), L, piece_props_default)).state)).toEqual([]);
    expect(checked(must(movePieces(seedState(), [1], 100, 50)).state)).toEqual([]);
    const small = stateWith([piece(0, rect(1000, 1000, 1200, 1100))]);
    expect(checked(must(rotatePieces(small, [0], { quarters: 1 }, 50)).state)).toEqual([]);
  });
});
