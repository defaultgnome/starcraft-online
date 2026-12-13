// Access points are segments lying exactly on one footprint edge (the engine's load check:
// distance 0, so both ends are integer points of the edge). They are snapped to the edge's
// integer lattice here.
import type { Point, Segment } from "../schema";
import { assert, at, cyclic } from "./assert";
import { type Loose, pointOnSegment, samePoint } from "./geometry";

/** First edge index i (footprint[i] -> footprint[i+1]) holding both ends, a != b; else null. */
export function accessPointEdge(footprint: readonly Point[], s: Segment): number | null {
  if (samePoint(s.a, s.b)) return null;
  for (let index = 0; index < footprint.length; index += 1) {
    const edge = { a: at(footprint, index), b: cyclic(footprint, index + 1) };
    if (pointOnSegment(s.a, edge) && pointOnSegment(s.b, edge)) return index;
  }
  return null;
}

/** Integer points exactly on the edge: step = (dx, dy) / gcd, `count` of them, ends included. */
export function edgeLattice(a: Point, b: Point): { step: Point; count: number } {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const divisor = gcd(Math.abs(dx), Math.abs(dy));
  assert(divisor > 0, "an edge has length");
  return { step: { x: dx / divisor + 0, y: dy / divisor + 0 }, count: divisor + 1 };
}

function gcd(a: number, b: number): number {
  let x = a;
  let y = b;
  // Euclid's remainder shrinks every step, so this ends within about 2 * log2(max) steps.
  for (let step = 0; step < 64 && y !== 0; step += 1) [x, y] = [y, x % y];
  return x;
}

/**
 * Projects two loose points onto edge `edge`, snaps each to the edge's lattice (and to `grid`
 * multiples along the edge where the lattice allows), and widens to distinct points. Null if the
 * edge index is out of range.
 */
export function constrainAccessPoint(
  footprint: readonly Point[],
  edge: number,
  from: Loose,
  to: Loose,
  grid: number,
): Segment | null {
  if (!Number.isInteger(edge) || edge < 0 || edge >= footprint.length) return null;
  const start = at(footprint, edge);
  const end = cyclic(footprint, edge + 1);
  const { step, count } = edgeLattice(start, end);
  const last = count - 1;
  const onGrid = (k: number): boolean => {
    const x = start.x + step.x * k;
    const y = start.y + step.y * k;
    return (step.x === 0 || x % grid === 0) && (step.y === 0 || y % grid === 0);
  };
  const target_from = Math.round(projectOnEdge(start, end, from) * last);
  const target_to = Math.round(projectOnEdge(start, end, to) * last);
  const k_from = nearestIndex(target_from, last, -1, onGrid);
  let k_to = nearestIndex(target_to, last, k_from, onGrid);
  if (k_to < 0) k_to = nearestIndex(target_to, last, k_from, () => true);
  const point_at = (k: number): Point => ({
    x: start.x + step.x * k + 0,
    y: start.y + step.y * k + 0,
  });
  return { a: point_at(k_from), b: point_at(k_to) };
}

/** Fraction along start -> end, clamped to 0..1. */
function projectOnEdge(start: Point, end: Point, p: Loose): number {
  const dx = end.x - start.x;
  const dy = end.y - start.y;
  const fraction = ((p.x - start.x) * dx + (p.y - start.y) * dy) / (dx * dx + dy * dy);
  return Math.min(Math.max(fraction, 0), 1);
}

/** The lattice index nearest `target` that is not `exclude` and passes `accept`; -1 if none. */
function nearestIndex(
  target: number,
  last: number,
  exclude: number,
  accept: (k: number) => boolean,
): number {
  const clamped = Math.min(Math.max(target, 0), last);
  for (let distance = 0; distance <= last; distance += 1) {
    for (const k of [clamped - distance, clamped + distance]) {
      if (k >= 0 && k <= last && k !== exclude && accept(k)) return k;
    }
  }
  // Every lattice point is rejected: the grid is the only filter, so fall back to any other.
  return exclude === -1 ? clamped : -1;
}

/**
 * After a transform keeping vertex count and order: keeps each access point at the same fraction
 * of its edge, re-snapped to the new edge's lattice. Off-edge ones are kept as they are.
 */
export function reprojectAccessPoints(
  before: readonly Point[],
  after: readonly Point[],
  access_points: readonly Segment[],
): Segment[] {
  assert(before.length === after.length, "a transform keeps the vertex count");
  return reproject(before, after, access_points, (edge) => edge);
}

/**
 * After a reshape that may renumber or add corners (a dragged wall end): each access point goes
 * to the edge facing the way its old edge faced once turned by `turn` radians, at the same
 * fraction of it.
 */
export function reprojectOntoFaces(
  before: readonly Point[],
  after: readonly Point[],
  access_points: readonly Segment[],
  turn: number,
): Segment[] {
  const angle = (points: readonly Point[], edge: number): number => {
    const [a, b] = [at(points, edge), cyclic(points, edge + 1)];
    return Math.atan2(b.y - a.y, b.x - a.x);
  };
  return reproject(before, after, access_points, (edge) => {
    const facing = angle(before, edge) + turn;
    const alignment = after.map((_, index) => Math.cos(angle(after, index) - facing));
    return alignment.indexOf(Math.max(...alignment));
  });
}

function reproject(
  before: readonly Point[],
  after: readonly Point[],
  access_points: readonly Segment[],
  newEdge: (edge: number) => number,
): Segment[] {
  return access_points.map((access) => {
    const edge = accessPointEdge(before, access);
    if (edge === null) return access;
    const old_start = at(before, edge);
    const old_end = cyclic(before, edge + 1);
    const target = newEdge(edge);
    const new_start = at(after, target);
    const new_end = cyclic(after, target + 1);
    const place = (p: Point): Loose => {
      const fraction = projectOnEdge(old_start, old_end, p);
      return {
        x: new_start.x + (new_end.x - new_start.x) * fraction,
        y: new_start.y + (new_end.y - new_start.y) * fraction,
      };
    };
    return constrainAccessPoint(after, target, place(access.a), place(access.b), 1) ?? access;
  });
}
