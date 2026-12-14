import { describe, expect, it } from "vitest";
import { terrain_count_max } from "../limits";
import type { Point } from "../schema";
import { accessPointEdge } from "./access";
import { hasPositiveWinding } from "./geometry";
import {
  addAccessPoint,
  addPolygon,
  addRectangle,
  deletePieces,
  groupPieces,
  movePieces,
  moveVertex,
  removeAccessPoint,
  rotatePieces,
  setBattlefield,
  setPieceProps,
  ungroupPieces,
} from "./ops";
import { type EditorState, piece_props_default } from "./state";
import { must, piece, rampState, rect, seedState, stateWith } from "./test-helpers";

const wall = piece_props_default;

describe("addPolygon / addRectangle", () => {
  it("adds a rectangle as one positive piece and never mutates its input", () => {
    const before = seedState();
    const result = must(addRectangle(before, { x: 3000, y: 100 }, { x: 2000, y: 400 }, wall));
    expect(before.pieces).toHaveLength(3);
    expect(result.state.pieces).toHaveLength(4);
    expect(result.ids).toEqual([3]);
    expect(hasPositiveWinding(result.state.pieces[3]?.footprint ?? [])).toBe(true);
    expect(result.state.next_id).toBe(4);
  });

  it("refuses a zero-width rectangle", () => {
    const result = addRectangle(seedState(), { x: 0, y: 0 }, { x: 0, y: 50 }, wall);
    expect(result).toEqual({ ok: false, reason: "The rectangle has no area" });
  });

  it("splits a concave outline into a group", () => {
    const L: Point[] = [
      { x: 0, y: 0 },
      { x: 2000, y: 0 },
      { x: 2000, y: 1000 },
      { x: 1000, y: 1000 },
      { x: 1000, y: 3000 },
      { x: 0, y: 3000 },
    ];
    const result = must(addPolygon(stateWith([]), L, wall));
    expect(result.ids).toHaveLength(2);
    const groups = result.state.pieces.map((p) => p.group);
    expect(groups).toEqual([0, 0]);
    expect(result.state.next_group).toBe(1);
  });

  it("refuses crossing edges, too few corners, too many corners", () => {
    const bow: Point[] = [
      { x: 0, y: 0 },
      { x: 100, y: 100 },
      { x: 100, y: 0 },
      { x: 0, y: 100 },
    ];
    expect(addPolygon(stateWith([]), bow, wall)).toEqual({ ok: false, reason: "Edges cross" });
    const line: Point[] = [
      { x: 0, y: 0 },
      { x: 100, y: 0 },
    ];
    expect(addPolygon(stateWith([]), line, wall)).toEqual({ ok: false, reason: "Too few corners" });
    const many = Array.from({ length: 65 }, (_, k) => ({ x: k, y: k * k }));
    const refused = addPolygon(stateWith([]), many, wall);
    expect(refused.ok).toBe(false);
  });

  it("refuses a 65th piece and outlines outside the battlefield", () => {
    const full = stateWith(
      Array.from({ length: terrain_count_max }, (_, id) => piece(id, rect(0, 0, 10, 10))),
    );
    const refused = addRectangle(full, { x: 0, y: 0 }, { x: 10, y: 10 }, wall);
    expect(refused.ok).toBe(false);
    const outside = addRectangle(stateWith([]), { x: -10, y: 0 }, { x: 10, y: 10 }, wall);
    expect(outside).toEqual({ ok: false, reason: "Outside the battlefield" });
  });

  it("forces new grass to size 2 and refuses bad sizes", () => {
    const ok = must(
      addRectangle(stateWith([]), { x: 0, y: 0 }, { x: 9, y: 9 }, { kind: "grass", size: 2 }),
    );
    expect(ok.state.pieces[0]?.size).toBe(2);
    const refused = addRectangle(
      stateWith([]),
      { x: 0, y: 0 },
      { x: 9, y: 9 },
      { kind: "grass", size: 5 },
    );
    expect(must(refused).state.pieces[0]?.size).toBe(2);
    const bad = addRectangle(
      stateWith([]),
      { x: 0, y: 0 },
      { x: 9, y: 9 },
      { kind: "wall", size: 256 },
    );
    expect(bad.ok).toBe(false);
  });
});

describe("movePieces / rotatePieces", () => {
  it("moves the stack, the group and the access points together", () => {
    const result = must(movePieces(seedState(), [1], 100, 50));
    expect(result.ids).toEqual([1, 2]);
    expect(result.state.pieces[1]?.footprint[0]).toEqual({ x: 700, y: 650 });
    expect(result.state.pieces[2]?.access_points[0]?.a).toEqual({ x: 1000, y: 850 });
  });

  it("refuses to leave the battlefield", () => {
    expect(movePieces(seedState(), [1], -601, 0).ok).toBe(false);
    expect(movePieces(seedState(), [0], 0.5, 0).ok).toBe(false);
    expect(movePieces(seedState(), [], 1, 0).ok).toBe(false);
  });

  it("rotates by quarters about the snapped selection centre, exactly", () => {
    const state = stateWith([piece(0, rect(1000, 1000, 1200, 1100))]);
    must(rotatePieces(state, [0], { quarters: 1 }, 50));
    const four = [1, 1, 1, 1].reduce<EditorState>(
      (current) => must(rotatePieces(current, [0], { quarters: 1 }, 50)).state,
      state,
    );
    expect(new Set(four.pieces[0]?.footprint.map((p) => `${p.x},${p.y}`))).toEqual(
      new Set(state.pieces[0]?.footprint.map((p) => `${p.x},${p.y}`)),
    );
  });

  it("keeps access points on their edges when rotating by degrees", () => {
    const result = must(rotatePieces(seedState(), [1], { degrees: 20 }, 1));
    for (const id of result.ids) {
      const rotated = result.state.pieces[id];
      for (const access of rotated?.access_points ?? []) {
        expect(accessPointEdge(rotated?.footprint ?? [], access)).not.toBeNull();
      }
    }
  });

  it("refuses a rotation that breaks a piece", () => {
    const thin: Point[] = [
      { x: 1000, y: 1000 },
      { x: 1032, y: 999 },
      { x: 1064, y: 1000 },
      { x: 1032, y: 1005 },
    ];
    const state = stateWith([piece(0, thin), piece(1, rect(942, 1005, 1000, 1011))]);
    const result = rotatePieces(state, [0, 1], { degrees: 46 }, 1);
    expect(result).toEqual({ ok: false, reason: "Rotation breaks a piece" });
  });
});

describe("deletePieces", () => {
  it("re-parents survivors to the removed piece's parent", () => {
    const state = stateWith([
      piece(0, rect(0, 0, 900, 900)),
      piece(1, rect(100, 100, 800, 800), { on: 0 }),
      piece(2, rect(200, 200, 700, 700), { on: 1 }),
    ]);
    const result = must(deletePieces(state, [1]));
    expect(result.state.pieces.map((p) => [p.id, p.on])).toEqual([
      [0, null],
      [2, 0],
    ]);
  });

  it("follows the chain through several deleted pieces and deletes whole groups", () => {
    const state = stateWith([
      piece(0, rect(0, 0, 900, 900)),
      piece(1, rect(100, 100, 800, 800), { on: 0, group: 0 }),
      piece(2, rect(200, 200, 700, 700), { on: 1, group: 0 }),
      piece(3, rect(300, 300, 600, 600), { on: 2 }),
    ]);
    const result = must(deletePieces(state, [2]));
    expect(result.ids).toEqual([1, 2]);
    expect(result.state.pieces.map((p) => [p.id, p.on])).toEqual([
      [0, null],
      [3, 0],
    ]);
  });
});

describe("moveVertex", () => {
  it("moves a corner and keeps access points on their edges", () => {
    const state = seedState();
    const result = must(moveVertex(state, 1, 3, { x: 500, y: 1500 }));
    const moved = result.state.pieces[1];
    expect(moved?.footprint[3]).toEqual({ x: 500, y: 1500 });
    expect(
      accessPointEdge(
        moved?.footprint ?? [],
        moved?.access_points[0] ?? { a: { x: 0, y: 0 }, b: { x: 0, y: 0 } },
      ),
    ).toBe(3);
  });

  it("refuses a corner that would make the piece concave, straight or outside", () => {
    const state = seedState();
    expect(moveVertex(state, 1, 2, { x: 700, y: 700 }).ok).toBe(false);
    expect(moveVertex(state, 1, 2, { x: 1800, y: 600 }).ok).toBe(false);
    expect(moveVertex(state, 1, 2, { x: 9000, y: 1500 }).ok).toBe(false);
    expect(moveVertex(state, 1, 9, { x: 1, y: 1 }).ok).toBe(false);
    expect(moveVertex(state, 99, 0, { x: 1, y: 1 }).ok).toBe(false);
  });
});

describe("setPieceProps", () => {
  it("sets size, kind, art and comment", () => {
    const result = must(
      setPieceProps(seedState(), [0], { size: 4, kind: "platform", art: "rock", comment: ["Hi"] }),
    );
    expect(result.state.pieces[0]).toMatchObject({
      size: 4,
      kind: "platform",
      art: "rock",
      comment: ["Hi"],
    });
  });

  it("makes grass size 2 and refuses other grass sizes", () => {
    const result = must(setPieceProps(seedState(), [0], { kind: "grass" }));
    expect(result.state.pieces[0]?.size).toBe(2);
    expect(setPieceProps(seedState(), [0], { kind: "grass", size: 3 }).ok).toBe(false);
    expect(setPieceProps(result.state, [0], { size: 3 }).ok).toBe(false);
    expect(setPieceProps(seedState(), [0], { size: 1.5 }).ok).toBe(false);
    expect(setPieceProps(seedState(), [0], { size: 256 }).ok).toBe(false);
  });

  it("stacks a piece, and refuses a cycle, itself, a missing parent and depth 5", () => {
    const state = seedState();
    expect(must(setPieceProps(state, [0], { on: 1 })).state.pieces[0]?.on).toBe(1);
    expect(setPieceProps(state, [1], { on: 2 }).ok).toBe(false);
    expect(setPieceProps(state, [1], { on: 1 }).ok).toBe(false);
    expect(setPieceProps(state, [1], { on: 42 }).ok).toBe(false);
    const chain = stateWith([
      piece(0, rect(0, 0, 90, 90)),
      piece(1, rect(0, 0, 80, 80), { on: 0 }),
      piece(2, rect(0, 0, 70, 70), { on: 1 }),
      piece(3, rect(0, 0, 60, 60), { on: 2 }),
      piece(4, rect(0, 0, 50, 50)),
    ]);
    expect(setPieceProps(chain, [4], { on: 3 }).ok).toBe(false);
    expect(setPieceProps(chain, [3], { on: null }).ok).toBe(true);
  });

  it("refuses an effective size past 255", () => {
    const tall = stateWith([
      piece(0, rect(0, 0, 90, 90), { size: 200 }),
      piece(1, rect(0, 0, 80, 80), { on: 0 }),
    ]);
    expect(setPieceProps(tall, [1], { size: 100 }).ok).toBe(false);
    expect(setPieceProps(tall, [1], { size: 55 }).ok).toBe(true);
  });
});

describe("access points", () => {
  it("adds one on an edge and refuses off-edge ones and a fifth", () => {
    const state = rampState();
    expect(addAccessPoint(state, 3, { a: { x: 5, y: 5 }, b: { x: 6, y: 6 } }).ok).toBe(false);
    const along_top = (k: number) => ({
      a: { x: 300 + k * 80, y: 900 },
      b: { x: 360 + k * 80, y: 900 },
    });
    let current = state;
    for (let k = 0; k < 3; k += 1) {
      current = must(addAccessPoint(current, 3, along_top(k))).state;
    }
    expect(current.pieces[3]?.access_points).toHaveLength(4);
    expect(addAccessPoint(current, 3, along_top(3)).ok).toBe(false);
  });

  it("refuses a platform and a wall", () => {
    const on_top = { a: { x: 700, y: 600 }, b: { x: 900, y: 600 } };
    const refused = { ok: false, reason: "Access points go on ramps" };
    expect(addAccessPoint(rampState(), 1, on_top)).toEqual(refused);
    const on_wall = { a: { x: 2400, y: 1600 }, b: { x: 2400, y: 1800 } };
    expect(addAccessPoint(rampState(), 0, on_wall)).toEqual(refused);
  });

  it("go when a ramp becomes something else, and stay on a legacy platform otherwise", () => {
    const flat = must(setPieceProps(rampState(), [3], { kind: "platform" }));
    expect(flat.state.pieces[3]?.access_points).toEqual([]);
    const resized = must(setPieceProps(rampState(), [1, 3], { size: 1 }));
    expect(resized.state.pieces[1]?.access_points).toHaveLength(1);
    expect(resized.state.pieces[3]?.access_points).toHaveLength(1);
  });

  it("removes one by index", () => {
    const result = must(removeAccessPoint(seedState(), 1, 0));
    expect(result.state.pieces[1]?.access_points).toEqual([]);
    expect(removeAccessPoint(seedState(), 1, 3).ok).toBe(false);
  });
});

describe("groups and the battlefield", () => {
  it("groups, then ungroups the whole group", () => {
    const grouped = must(groupPieces(seedState(), [0, 1]));
    expect(grouped.state.pieces.map((p) => p.group)).toEqual([0, 0, null]);
    expect(grouped.state.next_group).toBe(1);
    const free = must(ungroupPieces(grouped.state, [1]));
    expect(free.state.pieces.map((p) => p.group)).toEqual([null, null, null]);
    expect(groupPieces(seedState(), [0]).ok).toBe(false);
  });

  it("resizes within 1..8192 and refuses shrinking past a piece", () => {
    const state = seedState();
    expect(must(setBattlefield(state, { name: "New", width: 6000 })).state).toMatchObject({
      name: "New",
      width: 6000,
    });
    expect(setBattlefield(state, { width: 0 }).ok).toBe(false);
    expect(setBattlefield(state, { height: 8193 }).ok).toBe(false);
    expect(setBattlefield(state, { width: 2000 }).ok).toBe(false);
  });

  it("sets and clears the background art", () => {
    const with_art = must(setBattlefield(seedState(), { art: "bg.png" })).state;
    expect(with_art.art).toBe("bg.png");
    expect(must(setBattlefield(with_art, { name: "Kept" })).state.art).toBe("bg.png");
    expect(must(setBattlefield(with_art, { art: null })).state.art).toBeNull();
  });
});

describe("review fixes", () => {
  const loop = stateWith([
    piece(0, rect(0, 0, 90, 90), { on: 1 }),
    piece(1, rect(0, 0, 80, 80), { on: 0 }),
    piece(2, rect(0, 0, 70, 70)),
  ]);

  it("edits a piece of a file that already holds a broken stack", () => {
    expect(must(setPieceProps(loop, [2], { art: "x" })).state.pieces[2]?.art).toBe("x");
    expect(must(setPieceProps(loop, [0], { art: "x" })).state.pieces[0]?.art).toBe("x");
    expect(must(setPieceProps(loop, [0], { on: null })).state.pieces[0]?.on).toBeNull();
    expect(setPieceProps(loop, [2], { on: 0 }).ok).toBe(false);
  });

  it("refuses non-integer corners and does not keep the caller's object", () => {
    expect(addRectangle(stateWith([]), { x: 0.5, y: 0 }, { x: 9, y: 9 }, wall).ok).toBe(false);
    const half = [
      { x: 0, y: 0 },
      { x: 10.5, y: 0 },
      { x: 10, y: 10 },
    ];
    expect(addPolygon(stateWith([]), half, wall).ok).toBe(false);
    const state = seedState();
    expect(moveVertex(state, 1, 2, { x: 1800.5, y: 1500 }).ok).toBe(false);
    const to = { x: 1700, y: 1500 };
    const moved = must(moveVertex(state, 1, 2, to));
    expect(moved.state.pieces[1]?.footprint[2]).not.toBe(to);
  });
});
