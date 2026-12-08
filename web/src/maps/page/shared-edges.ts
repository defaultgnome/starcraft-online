// Which stretches of a piece's edge are shared with other pieces of its group. Split parts can
// meet at T-junctions, so an edge may be shared only along part of its length.
import type { Segment } from "../schema";

export interface EdgeRun {
  /** Fractions along the edge, 0 at `a` and 1 at `b`. */
  from: number;
  to: number;
  shared: boolean;
}

/** The edge cut into solid and shared runs, in order along it. */
export function edgeRuns(edge: Segment, others: readonly Segment[]): EdgeRun[] {
  const overlaps = others.flatMap((other) => overlapOf(edge, other));
  const merged = mergeIntervals(overlaps);
  const runs: EdgeRun[] = [];
  let cursor = 0;
  for (const [from, to] of merged) {
    if (from > cursor) runs.push({ from: cursor, to: from, shared: false });
    runs.push({ from, to, shared: true });
    cursor = to;
  }
  if (cursor < 1) runs.push({ from: cursor, to: 1, shared: false });
  return runs;
}

/** The interval of `edge` that `other` lies along, if collinear and longer than a point. */
function overlapOf(edge: Segment, other: Segment): [number, number][] {
  const dx = edge.b.x - edge.a.x;
  const dy = edge.b.y - edge.a.y;
  const side = (p: { x: number; y: number }) => dx * (p.y - edge.a.y) - dy * (p.x - edge.a.x);
  if (side(other.a) !== 0 || side(other.b) !== 0) return [];
  const length_squared = dx * dx + dy * dy;
  const along = (p: { x: number; y: number }) =>
    ((p.x - edge.a.x) * dx + (p.y - edge.a.y) * dy) / length_squared;
  const from = Math.max(Math.min(along(other.a), along(other.b)), 0);
  const to = Math.min(Math.max(along(other.a), along(other.b)), 1);
  return to > from ? [[from, to]] : [];
}

function mergeIntervals(intervals: [number, number][]): [number, number][] {
  const sorted = [...intervals].sort((p, q) => p[0] - q[0]);
  const merged: [number, number][] = [];
  for (const [from, to] of sorted) {
    const last = merged.at(-1);
    if (last !== undefined && from <= last[1]) last[1] = Math.max(last[1], to);
    else merged.push([from, to]);
  }
  return merged;
}
