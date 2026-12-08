// Hit testing for pointer input. Radii are in world units (1/100 inch); the page converts
// from pixels. Distances are floats: nothing here is stored.
import type { Point, Segment } from "../schema";
import { at, cyclic } from "./assert";
import { type Loose, containsPoint, signedArea2 } from "./geometry";
import { effectiveSize } from "./stack";
import type { EditorState, Piece, PieceId } from "./state";

/** Topmost piece under `p`: highest effective size, then later in the list. */
export function pieceAt(state: EditorState, p: Loose): PieceId | null {
  let best: PieceId | null = null;
  let best_size = -1;
  for (const piece of state.pieces) {
    if (!pieceContains(piece, p)) continue;
    const size = effectiveSize(state, piece.id);
    if (size >= best_size) {
      best = piece.id;
      best_size = size;
    }
  }
  return best;
}

/** Inside or on an edge; a piece loaded with the wrong winding still answers. */
function pieceContains(piece: Piece, p: Loose): boolean {
  const ordered =
    signedArea2(piece.footprint) < 0 ? [...piece.footprint].reverse() : piece.footprint;
  return containsPoint(ordered, p);
}

export function vertexAt(piece: Piece, p: Loose, radius: number): number | null {
  return nearestWithin(piece.footprint, (vertex) => distance(vertex, p), radius);
}

/** Index i of the edge footprint[i] -> footprint[i+1] nearest `p` within `radius`. */
export function edgeAt(piece: Piece, p: Loose, radius: number): number | null {
  const edges = piece.footprint.map((a, index) => ({ a, b: cyclic(piece.footprint, index + 1) }));
  return nearestWithin(edges, (edge) => distanceToSegment(p, edge), radius);
}

export function accessPointAt(piece: Piece, p: Loose, radius: number): number | null {
  return nearestWithin(piece.access_points, (access) => distanceToSegment(p, access), radius);
}

/** Nearest vertex of any piece within radius, for snapping to neighbours. */
export function nearestVertex(
  state: EditorState,
  p: Loose,
  radius: number,
  exclude: readonly PieceId[],
): Point | null {
  let best: Point | null = null;
  let best_distance = radius;
  for (const piece of state.pieces) {
    if (exclude.includes(piece.id)) continue;
    for (const vertex of piece.footprint) {
      const gap = distance(vertex, p);
      if (gap <= best_distance) {
        best = vertex;
        best_distance = gap;
      }
    }
  }
  return best === null ? null : { x: best.x, y: best.y };
}

function nearestWithin<T>(
  items: readonly T[],
  gap: (item: T) => number,
  radius: number,
): number | null {
  let best: number | null = null;
  let best_gap = radius;
  for (let index = 0; index < items.length; index += 1) {
    const here = gap(at(items, index));
    if (here <= best_gap) {
      best = index;
      best_gap = here;
    }
  }
  return best;
}

function distance(a: Loose, b: Loose): number {
  return Math.hypot(a.x - b.x, a.y - b.y);
}

function distanceToSegment(p: Loose, s: Segment): number {
  const dx = s.b.x - s.a.x;
  const dy = s.b.y - s.a.y;
  const length_squared = dx * dx + dy * dy;
  if (length_squared === 0) return distance(p, s.a);
  const fraction = ((p.x - s.a.x) * dx + (p.y - s.a.y) * dy) / length_squared;
  const clamped = Math.min(Math.max(fraction, 0), 1);
  return distance(p, { x: s.a.x + dx * clamped, y: s.a.y + dy * clamped });
}
