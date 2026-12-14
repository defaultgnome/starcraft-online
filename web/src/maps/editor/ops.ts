// Edits as pure functions: each returns a new state or a reason shown to the player verbatim.
// The editor's battlefield bounds (every vertex inside the battlefield) are stricter than the
// engine's load check.
import {
  access_point_count_max,
  battlefield_side_max,
  drawn_vertex_count_max,
  effective_size_max,
  footprint_vertex_count_max,
  grass_size,
  terrain_count_max,
} from "../limits";
import type { Point, Segment, TerrainKind } from "../schema";
import { accessPointEdge, reprojectAccessPoints, reprojectOntoFaces } from "./access";
import { assert, at } from "./assert";
import {
  boundingBox,
  hasPositiveWinding,
  isConvex,
  isSimple,
  normalizeFootprint,
  rotateDegrees,
  rotateQuarter,
  samePoint,
  snapToGrid,
  translate,
} from "./geometry";
import { splitConvex } from "./split";
import { brokenStacks, expandGroups, expandSelection, pieceIndex, stackProblem } from "./stack";
import type { EditorState, Piece, PieceId, PieceProps } from "./state";
import { dragWallEnd, wallCorners } from "./wall";

export type OpResult =
  | { ok: true; state: EditorState; ids: PieceId[] }
  | { ok: false; reason: string };

export interface PiecePatch {
  size?: number;
  kind?: TerrainKind;
  on?: PieceId | null;
  art?: string | null;
  comment?: string[];
}

export function addPolygon(
  state: EditorState,
  points: readonly Point[],
  props: PieceProps,
): OpResult {
  if (points.length > drawn_vertex_count_max) {
    return refuse(`Too many corners (at most ${drawn_vertex_count_max})`);
  }
  // A new grass piece is always size 2, whatever the toolbar says.
  const size = props.kind === "grass" ? grass_size : sizeFor(props.kind, props.size);
  if (typeof size === "string") return refuse(size);
  if (!points.every(isWhole)) return refuse("Corners are whole numbers");
  if (!points.every((p) => inBattlefield(state, p))) return refuse("Outside the battlefield");
  const outline = normalizeFootprint(points);
  // A bow tie of equal halves has no net area, so it normalizes to nothing: say why.
  if (outline === null) return refuse(isSimple(points) ? "Too few corners" : "Edges cross");
  if (!isSimple(outline)) return refuse("Edges cross");
  const parts = isFootprint(outline) ? [outline] : splitConvex(outline);
  if (parts === null) return refuse("Edges cross");
  if (state.pieces.length + parts.length > terrain_count_max) {
    return refuse(`Too many pieces (at most ${terrain_count_max})`);
  }
  const group = parts.length > 1 ? state.next_group : null;
  const created = parts.map((footprint, offset) =>
    newPiece(state.next_id + offset, footprint, props.kind, size, group),
  );
  const next: EditorState = {
    ...state,
    pieces: [...state.pieces, ...created],
    next_id: state.next_id + created.length,
    next_group: group === null ? state.next_group : state.next_group + 1,
  };
  return accept(
    next,
    created.map((piece) => piece.id),
  );
}

export function addRectangle(state: EditorState, a: Point, b: Point, props: PieceProps): OpResult {
  if (!isWhole(a) || !isWhole(b)) return refuse("Corners are whole numbers");
  const left = Math.min(a.x, b.x);
  const right = Math.max(a.x, b.x);
  const top = Math.min(a.y, b.y);
  const bottom = Math.max(a.y, b.y);
  if (left === right || top === bottom) return refuse("The rectangle has no area");
  const corners = [
    { x: left, y: top },
    { x: right, y: top },
    { x: right, y: bottom },
    { x: left, y: bottom },
  ];
  return addPolygon(state, corners, props);
}

export function addWall(state: EditorState, from: Point, to: Point, props: PieceProps): OpResult {
  return addPolygon(state, wallCorners(state, from, to), props);
}

export function movePieces(
  state: EditorState,
  ids: readonly PieceId[],
  dx: number,
  dy: number,
): OpResult {
  if (!Number.isInteger(dx) || !Number.isInteger(dy)) return refuse("Moves are whole numbers");
  const chosen = expandSelection(state, ids);
  if (chosen.length === 0) return refuse("Nothing selected");
  const moved = mapPieces(state, chosen, (piece) => ({
    ...piece,
    footprint: translate(piece.footprint, dx, dy),
    access_points: piece.access_points.map((s) => ({
      a: shifted(s.a, dx, dy),
      b: shifted(s.b, dx, dy),
    })),
  }));
  if (!fitsBattlefield(moved, chosen)) return refuse("Pieces would leave the battlefield");
  return accept(moved, chosen);
}

export function rotatePieces(
  state: EditorState,
  ids: readonly PieceId[],
  rotation: { quarters: number } | { degrees: number },
  grid: number,
): OpResult {
  const chosen = expandSelection(state, ids);
  if (chosen.length === 0) return refuse("Nothing selected");
  const everything = chosen.flatMap((id) => at(state.pieces, pieceIndex(state, id)).footprint);
  const box = boundingBox(everything);
  const center = snapToGrid(
    { x: (box.min.x + box.max.x) / 2, y: (box.min.y + box.max.y) / 2 },
    grid,
  );
  const rotated = mapPieces(state, chosen, (piece) => rotatedPiece(piece, center, rotation));
  const broken = chosen.some(
    (id) => !hasPositiveWinding(at(rotated.pieces, pieceIndex(rotated, id)).footprint),
  );
  if (broken) return refuse("Rotation breaks a piece");
  if (!fitsBattlefield(rotated, chosen)) return refuse("Pieces would leave the battlefield");
  return accept(rotated, chosen);
}

function rotatedPiece(
  piece: Piece,
  center: Point,
  rotation: { quarters: number } | { degrees: number },
): Piece {
  if ("quarters" in rotation) {
    const points = (s: Segment): Segment => ({
      a: at(rotateQuarter([s.a], center, rotation.quarters), 0),
      b: at(rotateQuarter([s.b], center, rotation.quarters), 0),
    });
    const footprint = rotateQuarter(piece.footprint, center, rotation.quarters);
    return { ...piece, footprint, access_points: piece.access_points.map(points) };
  }
  const footprint = rotateDegrees(piece.footprint, center, rotation.degrees);
  const access_points = reprojectAccessPoints(piece.footprint, footprint, piece.access_points);
  return { ...piece, footprint, access_points };
}

/** Removes the pieces and their groups; stacked survivors take the removed piece's parent. */
export function deletePieces(state: EditorState, ids: readonly PieceId[]): OpResult {
  const removed = expandGroups(state, ids);
  if (removed.length === 0) return refuse("Nothing selected");
  const gone = new Set(removed);
  const parent_of = (id: PieceId): PieceId | null => {
    let current: PieceId | null = id;
    // The chain is at most as long as the piece list; a cycle ends at the bound.
    for (
      let step = 0;
      step <= state.pieces.length && current !== null && gone.has(current);
      step += 1
    ) {
      current = at(state.pieces, pieceIndex(state, current)).on;
    }
    return current !== null && gone.has(current) ? null : current;
  };
  const pieces = state.pieces
    .filter((piece) => !gone.has(piece.id))
    .map((piece) =>
      piece.on !== null && gone.has(piece.on) ? { ...piece, on: parent_of(piece.on) } : piece,
    );
  return accept({ ...state, pieces }, removed);
}

export function moveVertex(state: EditorState, id: PieceId, index: number, to: Point): OpResult {
  const position = pieceIndex(state, id);
  if (position < 0) return refuse("No such piece");
  const piece = at(state.pieces, position);
  if (!Number.isInteger(index) || index < 0 || index >= piece.footprint.length) {
    return refuse("No such corner");
  }
  if (!isWhole(to)) return refuse("Corners are whole numbers");
  if (!inBattlefield(state, to)) return refuse("Outside the battlefield");
  if (samePoint(to, at(piece.footprint, index))) return accept(state, [id]);
  const moved_to = { x: to.x, y: to.y };
  const wall = piece.kind === "wall" ? dragWallEnd(state, piece.footprint, index, moved_to) : null;
  const footprint =
    wall === null
      ? piece.footprint.map((p, at_index) => (at_index === index ? moved_to : p))
      : normalizeFootprint(wall.corners);
  if (footprint === null) return refuse("The wall has no length");
  if (!hasPositiveWinding(footprint)) return refuse("The piece must stay convex");
  // A regenerated wall may number or trim its corners differently, so faces are matched by heading.
  const access_points =
    wall === null
      ? reprojectAccessPoints(piece.footprint, footprint, piece.access_points)
      : reprojectOntoFaces(piece.footprint, footprint, piece.access_points, wall.turn);
  const moved = mapPieces(state, [id], () => ({ ...piece, footprint, access_points }));
  return accept(moved, [id]);
}

export function setPieceProps(
  state: EditorState,
  ids: readonly PieceId[],
  patch: PiecePatch,
): OpResult {
  const chosen = ids.filter((id) => pieceIndex(state, id) >= 0);
  if (chosen.length === 0) return refuse("Nothing selected");
  if (patch.on !== undefined && patch.on !== null && pieceIndex(state, patch.on) < 0) {
    return refuse("No such piece to stack on");
  }
  if (patch.on !== undefined && patch.on !== null && chosen.includes(patch.on)) {
    return refuse("A piece cannot stand on itself");
  }
  let patched = state;
  for (const id of chosen) {
    const piece = at(state.pieces, pieceIndex(state, id));
    const updated = patchedPiece(piece, patch);
    if (typeof updated === "string") return refuse(updated);
    patched = mapPieces(patched, [id], () => updated);
  }
  // Only what this patch breaks refuses it: a loaded file may hold other broken stacks.
  const before = brokenStacks(state);
  const introduced = [...brokenStacks(patched)].some((id) => !before.has(id));
  if (introduced) return refuse(stackProblem(patched) ?? "A stack is not valid");
  return accept(patched, chosen);
}

function patchedPiece(piece: Piece, patch: PiecePatch): Piece | string {
  const kind = patch.kind ?? piece.kind;
  const size = sizeFor(kind, patch.size ?? (kind === "grass" ? grass_size : piece.size));
  if (typeof size === "string") return size;
  return {
    ...piece,
    kind,
    size,
    // Access points go on ramps only. A stored platform keeps its own until it changes kind.
    access_points: piece.kind === "ramp" && kind !== "ramp" ? [] : piece.access_points,
    on: patch.on === undefined ? piece.on : patch.on,
    art: patch.art === undefined ? piece.art : patch.art,
    comment: patch.comment === undefined ? piece.comment : [...patch.comment],
  };
}

export function addAccessPoint(state: EditorState, id: PieceId, segment: Segment): OpResult {
  const position = pieceIndex(state, id);
  if (position < 0) return refuse("No such piece");
  const piece = at(state.pieces, position);
  if (piece.kind !== "ramp") return refuse("Access points go on ramps");
  if (piece.access_points.length >= access_point_count_max) {
    return refuse(`A piece has at most ${access_point_count_max} access points`);
  }
  if (accessPointEdge(piece.footprint, segment) === null) {
    return refuse("An access point lies along one edge");
  }
  const added = { ...piece, access_points: [...piece.access_points, copySegment(segment)] };
  return accept(
    mapPieces(state, [id], () => added),
    [id],
  );
}

export function removeAccessPoint(state: EditorState, id: PieceId, index: number): OpResult {
  const position = pieceIndex(state, id);
  if (position < 0) return refuse("No such piece");
  const piece = at(state.pieces, position);
  if (!Number.isInteger(index) || index < 0 || index >= piece.access_points.length) {
    return refuse("No such access point");
  }
  const kept = piece.access_points.filter((_, at_index) => at_index !== index);
  return accept(
    mapPieces(state, [id], () => ({ ...piece, access_points: kept })),
    [id],
  );
}

export function groupPieces(state: EditorState, ids: readonly PieceId[]): OpResult {
  const chosen = expandGroups(state, ids);
  if (chosen.length < 2) return refuse("Select at least two pieces to group");
  const group = state.next_group;
  const grouped = mapPieces(state, chosen, (piece) => ({ ...piece, group }));
  return accept({ ...grouped, next_group: group + 1 }, chosen);
}

export function ungroupPieces(state: EditorState, ids: readonly PieceId[]): OpResult {
  const chosen = expandGroups(state, ids);
  if (chosen.length === 0) return refuse("Nothing selected");
  return accept(
    mapPieces(state, chosen, (piece) => ({ ...piece, group: null })),
    chosen,
  );
}

export function setBattlefield(
  state: EditorState,
  patch: { name?: string; width?: number; height?: number; art?: string | null },
): OpResult {
  const width = patch.width ?? state.width;
  const height = patch.height ?? state.height;
  for (const side of [width, height]) {
    if (!Number.isInteger(side) || side < 1 || side > battlefield_side_max) {
      return refuse(`Sides are whole numbers from 1 to ${battlefield_side_max}`);
    }
  }
  const art = patch.art === undefined ? state.art : patch.art;
  const resized = { ...state, name: patch.name ?? state.name, width, height, art };
  const all = state.pieces.map((piece) => piece.id);
  if (!fitsBattlefield(resized, all)) return refuse("Pieces extend past the new size");
  return accept(resized, []);
}

function refuse(reason: string): OpResult {
  return { ok: false, reason };
}

function accept(state: EditorState, ids: PieceId[]): OpResult {
  return { ok: true, state, ids };
}

/** The size a piece of `kind` takes, or a reason it cannot. Grass is always size 2. */
function sizeFor(kind: TerrainKind, size: number): number | string {
  if (kind === "grass") return size === grass_size ? grass_size : "Grass is always size 2";
  const ok = Number.isInteger(size) && size >= 0 && size <= effective_size_max;
  return ok ? size : `Size is a whole number from 0 to ${effective_size_max}`;
}

function isFootprint(outline: readonly Point[]): boolean {
  return outline.length <= footprint_vertex_count_max && hasPositiveWinding(outline);
}

function newPiece(
  id: PieceId,
  footprint: Point[],
  kind: TerrainKind,
  size: number,
  group: number | null,
): Piece {
  assert(isConvex(footprint), "a new piece is convex");
  return { id, footprint, size, kind, on: null, access_points: [], group, art: null, comment: [] };
}

function isWhole(p: Point): boolean {
  return Number.isInteger(p.x) && Number.isInteger(p.y);
}

function inBattlefield(state: EditorState, p: Point): boolean {
  return p.x >= 0 && p.y >= 0 && p.x <= state.width && p.y <= state.height;
}

function fitsBattlefield(state: EditorState, ids: readonly PieceId[]): boolean {
  return ids.every((id) => {
    const piece = at(state.pieces, pieceIndex(state, id));
    return piece.footprint.every((p) => inBattlefield(state, p));
  });
}

function mapPieces(
  state: EditorState,
  ids: readonly PieceId[],
  change: (piece: Piece) => Piece,
): EditorState {
  const chosen = new Set(ids);
  return {
    ...state,
    pieces: state.pieces.map((piece) => (chosen.has(piece.id) ? change(piece) : piece)),
  };
}

function shifted(p: Point, dx: number, dy: number): Point {
  return { x: p.x + dx + 0, y: p.y + dy + 0 };
}

function copySegment(s: Segment): Segment {
  return { a: { x: s.a.x, y: s.a.y }, b: { x: s.b.x, y: s.b.y } };
}
