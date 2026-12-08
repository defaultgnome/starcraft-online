// Integer geometry on footprints, ported from `engine/src/geometry/polygon.zig` and
// `int_math.zig`. Coordinates stay below 2^15, so every product is below 2^31 and exact in a
// double. Nothing here stores a float: rounding functions return whole numbers without `-0`.
import type { Point, Segment } from "../schema";
import { assert, at, cyclic } from "./assert";

export interface Loose {
  x: number;
  y: number;
}

/** Z component of (b - a) x (c - b): positive for the engine's winding. */
export function turn(a: Point, b: Point, c: Point): number {
  return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
}

/** Z component of (a - origin) x (b - origin). */
export function cross(origin: Loose, a: Loose, b: Loose): number {
  return (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x);
}

/** Load check for footprints: strictly convex and simple (winds exactly once). */
export function isConvex(footprint: readonly Point[]): boolean {
  if (footprint.length < 3) return false;
  let turn_sign = 0;
  let x_direction = 0;
  let x_direction_flips = 0;
  for (let index = 0; index < footprint.length; index += 1) {
    const a = at(footprint, index);
    const b = cyclic(footprint, index + 1);
    const c = cyclic(footprint, index + 2);
    const turned = Math.sign(turn(a, b, c));
    if (turned === 0) return false;
    if (turn_sign === 0) turn_sign = turned;
    if (turned !== turn_sign) return false;
    const step = Math.sign(b.x - a.x);
    if (step !== 0) {
      if (x_direction !== 0 && step !== x_direction) x_direction_flips += 1;
      x_direction = step;
    }
  }
  // The flip between the last and first x step is not counted above, hence 2 not 3.
  return x_direction_flips <= 2;
}

/** Convex, with `turn > 0` at every vertex: clockwise on screen, where y points down. */
export function hasPositiveWinding(footprint: readonly Point[]): boolean {
  if (!isConvex(footprint)) return false;
  return turn(at(footprint, 0), at(footprint, 1), at(footprint, 2)) > 0;
}

/** Twice the signed area; positive is the engine's winding. */
export function signedArea2(polygon: readonly Point[]): number {
  let sum = 0;
  for (let index = 0; index < polygon.length; index += 1) {
    const a = at(polygon, index);
    const b = cyclic(polygon, index + 1);
    sum += a.x * b.y - b.x * a.y;
  }
  return sum;
}

/** Drops repeats and collinear vertices, orients positive; null if under 3 remain or no area. */
export function normalizeFootprint(points: readonly Point[]): Point[] | null {
  let kept = dropRepeats(points);
  // Each pass removes at least one vertex or stops, so `points.length` passes suffice.
  for (let pass = 0; pass <= points.length; pass += 1) {
    const next = dropCollinear(kept);
    if (next.length === kept.length) break;
    kept = dropRepeats(next);
  }
  if (kept.length < 3) return null;
  const area2 = signedArea2(kept);
  if (area2 === 0) return null;
  return area2 > 0 ? kept : kept.reverse();
}

function dropRepeats(points: readonly Point[]): Point[] {
  const kept: Point[] = [];
  for (const point of points) {
    const last = kept[kept.length - 1];
    if (last === undefined || !samePoint(last, point)) kept.push({ x: point.x, y: point.y });
  }
  while (kept.length > 1 && samePoint(at(kept, 0), at(kept, kept.length - 1))) kept.pop();
  return kept;
}

function dropCollinear(points: readonly Point[]): Point[] {
  if (points.length < 3) return [...points];
  return points.filter((point, index) => {
    const before = cyclic(points, index - 1);
    const after = cyclic(points, index + 1);
    return turn(before, point, after) !== 0;
  });
}

export function samePoint(a: Loose, b: Loose): boolean {
  return a.x === b.x && a.y === b.y;
}

/** No two non-adjacent edges touch (an edge shares its end points with its neighbours only). */
export function isSimple(polygon: readonly Point[]): boolean {
  const count = polygon.length;
  for (let first = 0; first < count; first += 1) {
    for (let second = first + 1; second < count; second += 1) {
      const adjacent = second === first + 1 || (first === 0 && second === count - 1);
      if (adjacent) continue;
      const one = { a: at(polygon, first), b: cyclic(polygon, first + 1) };
      const two = { a: at(polygon, second), b: cyclic(polygon, second + 1) };
      if (segmentsTouch(one, two)) return false;
    }
  }
  return true;
}

function segmentsTouch(one: Segment, two: Segment): boolean {
  const d1 = Math.sign(cross(one.a, one.b, two.a));
  const d2 = Math.sign(cross(one.a, one.b, two.b));
  const d3 = Math.sign(cross(two.a, two.b, one.a));
  const d4 = Math.sign(cross(two.a, two.b, one.b));
  if (d1 * d2 < 0 && d3 * d4 < 0) return true;
  if (d1 === 0 && pointOnSegment(two.a, one)) return true;
  if (d2 === 0 && pointOnSegment(two.b, one)) return true;
  if (d3 === 0 && pointOnSegment(one.a, two)) return true;
  return d4 === 0 && pointOnSegment(one.b, two);
}

/** Exactly on the segment, end points included. */
export function pointOnSegment(p: Loose, s: Segment): boolean {
  if (cross(s.a, s.b, p) !== 0) return false;
  const inside_x = p.x >= Math.min(s.a.x, s.b.x) && p.x <= Math.max(s.a.x, s.b.x);
  const inside_y = p.y >= Math.min(s.a.y, s.b.y) && p.y <= Math.max(s.a.y, s.b.y);
  return inside_x && inside_y;
}

/** Inside or on the edge of a footprint with positive winding. */
export function containsPoint(footprint: readonly Point[], p: Loose): boolean {
  for (let index = 0; index < footprint.length; index += 1) {
    if (cross(at(footprint, index), cyclic(footprint, index + 1), p) < 0) return false;
  }
  return true;
}

/** Nearest multiple of `grid`, ties up. */
export function snapToGrid(p: Loose, grid: number): Point {
  assert(Number.isInteger(grid) && grid >= 1, "grid is a positive whole number");
  return { x: Math.round(p.x / grid) * grid + 0, y: Math.round(p.y / grid) * grid + 0 };
}

export function clampToRect(p: Point, width: number, height: number): Point {
  return { x: Math.min(Math.max(p.x, 0), width) + 0, y: Math.min(Math.max(p.y, 0), height) + 0 };
}

export function translate(points: readonly Point[], dx: number, dy: number): Point[] {
  return points.map((p) => ({ x: p.x + dx + 0, y: p.y + dy + 0 }));
}

/** Clockwise on screen (y down): (x,y) -> (cx-(y-cy), cy+(x-cx)) per quarter. Exact. */
export function rotateQuarter(points: readonly Point[], center: Point, quarters: number): Point[] {
  assert(Number.isInteger(quarters), "quarters is whole");
  const count = ((quarters % 4) + 4) % 4;
  let result = points.map((p) => ({ x: p.x, y: p.y }));
  for (let quarter = 0; quarter < count; quarter += 1) {
    result = result.map((p) => ({
      x: center.x - (p.y - center.y) + 0,
      y: center.y + (p.x - center.x) + 0,
    }));
  }
  return result;
}

/** Rounded to 1/100"; may break convexity, so callers re-check. */
export function rotateDegrees(points: readonly Point[], center: Loose, degrees: number): Point[] {
  const radians = (degrees * Math.PI) / 180;
  const cosine = Math.cos(radians);
  const sine = Math.sin(radians);
  return points.map((p) => {
    const dx = p.x - center.x;
    const dy = p.y - center.y;
    return {
      x: Math.round(center.x + dx * cosine - dy * sine) + 0,
      y: Math.round(center.y + dx * sine + dy * cosine) + 0,
    };
  });
}

export function boundingBox(points: readonly Point[]): { min: Point; max: Point } {
  const first = at(points, 0);
  const min = { x: first.x, y: first.y };
  const max = { x: first.x, y: first.y };
  for (const p of points) {
    min.x = Math.min(min.x, p.x);
    min.y = Math.min(min.y, p.y);
    max.x = Math.max(max.x, p.x);
    max.y = Math.max(max.y, p.y);
  }
  return { min, max };
}

/** Mean of the vertices (inside a convex footprint); a float, for labels only. */
export function centroid(points: readonly Point[]): { x: number; y: number } {
  assert(points.length > 0, "centroid of no points");
  let x = 0;
  let y = 0;
  for (const p of points) {
    x += p.x;
    y += p.y;
  }
  return { x: x / points.length, y: y / points.length };
}
