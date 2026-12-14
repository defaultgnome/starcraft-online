// Builders shared by the editor tests.
import type { Point } from "../schema";
import { type EditorState, type Piece, emptyState } from "./state";

export function rect(left: number, top: number, right: number, bottom: number): Point[] {
  return [
    { x: left, y: top },
    { x: right, y: top },
    { x: right, y: bottom },
    { x: left, y: bottom },
  ];
}

export function piece(id: number, footprint: Point[], patch: Partial<Piece> = {}): Piece {
  return {
    id,
    footprint,
    size: 2,
    kind: "platform",
    on: null,
    access_points: [],
    group: null,
    art: null,
    comment: [],
    ...patch,
  };
}

export function stateWith(pieces: Piece[], width = 5400, height = 3600): EditorState {
  const state = emptyState("Test", width, height);
  const next_group = pieces.reduce((most, p) => Math.max(most, (p.group ?? -1) + 1), 0);
  return { ...state, pieces, next_id: pieces.length, next_group };
}

/** The T1 seed map: wall, platform with an access point, platform stacked on it. */
export function seedState(): EditorState {
  return stateWith([
    piece(0, rect(2400, 1500, 3000, 2100), { size: 3, kind: "wall" }),
    piece(1, rect(600, 600, 1800, 1500), {
      access_points: [{ a: { x: 600, y: 900 }, b: { x: 600, y: 1200 } }],
    }),
    piece(2, rect(900, 700, 1500, 1100), {
      on: 1,
      access_points: [{ a: { x: 900, y: 800 }, b: { x: 900, y: 1000 } }],
    }),
  ]);
}

/** The seed map plus a ramp with an access point on its left edge. */
export function rampState(): EditorState {
  const ramp = piece(3, rect(300, 900, 600, 1200), {
    size: 1,
    kind: "ramp",
    access_points: [{ a: { x: 300, y: 900 }, b: { x: 300, y: 1200 } }],
  });
  return stateWith([...seedState().pieces, ramp]);
}

export function must<T extends { ok: boolean }>(result: T): Extract<T, { ok: true }> {
  if (!result.ok) throw new Error(`expected ok: ${JSON.stringify(result)}`);
  return result as Extract<T, { ok: true }>;
}
