// Splits a drawn outline into convex footprints: ear clipping, then Hertel-Mehlhorn merging.
// Parts only use vertices of the outline. A part drops collinear vertices (the engine rejects
// them), so a shared boundary may be one part's edge against a piece of a neighbour's longer
// edge: parts overlap along it exactly but do not always share identical edges.
import { footprint_vertex_count_max } from "../limits";
import type { Point } from "../schema";
import { assert, at, cyclic } from "./assert";
import { cross, hasPositiveWinding, isSimple, normalizeFootprint, turn } from "./geometry";

/** A part as indices into the outline, in positive winding. */
type Part = number[];

/**
 * Convex parts of a simple polygon, each positive and within `footprint_vertex_count_max`;
 * vertices are a subset of the input. Null if the outline is not simple.
 */
export function splitConvex(polygon: readonly Point[]): Point[][] | null {
  const outline = normalizeFootprint(polygon);
  if (outline === null) return null;
  if (!isSimple(outline)) return null;
  if (isValidFootprint(outline)) return [outline];
  const triangles = clipEars(outline);
  if (triangles === null) return null;
  const parts = mergeParts(outline, triangles);
  const footprints: Point[][] = [];
  for (const part of parts) {
    const footprint = normalizeFootprint(part.map((index) => at(outline, index)));
    assert(footprint !== null, "a merged part has area");
    footprints.push(footprint);
  }
  return footprints.sort(compareLowestVertex);
}

function isValidFootprint(footprint: readonly Point[]): boolean {
  return footprint.length <= footprint_vertex_count_max && hasPositiveWinding(footprint);
}

function clipEars(outline: readonly Point[]): Part[] | null {
  const remaining = outline.map((_, index) => index);
  const triangles: Part[] = [];
  const iterations_max = outline.length * outline.length;
  for (let iteration = 0; iteration < iterations_max; iteration += 1) {
    if (remaining.length < 3) return triangles;
    const ear = findEar(outline, remaining);
    if (ear === null) return null;
    const [previous, current, next] = neighbours(remaining, ear);
    // A collinear vertex has no triangle; dropping it keeps the outline's shape.
    if (turn(at(outline, previous), at(outline, current), at(outline, next)) > 0) {
      triangles.push([previous, current, next]);
    }
    remaining.splice(ear, 1);
  }
  return null;
}

function neighbours(remaining: readonly number[], position: number): [number, number, number] {
  return [
    cyclic(remaining, position - 1),
    at(remaining, position),
    cyclic(remaining, position + 1),
  ];
}

function findEar(outline: readonly Point[], remaining: readonly number[]): number | null {
  for (let position = 0; position < remaining.length; position += 1) {
    const [previous, current, next] = neighbours(remaining, position);
    const sign = turn(at(outline, previous), at(outline, current), at(outline, next));
    if (sign === 0) return position;
    if (sign < 0) continue;
    if (!triangleHoldsVertex(outline, remaining, [previous, current, next])) return position;
  }
  return null;
}

function triangleHoldsVertex(
  outline: readonly Point[],
  remaining: readonly number[],
  corners: readonly [number, number, number],
): boolean {
  const [a, b, c] = corners.map((index) => at(outline, index));
  assert(a !== undefined && b !== undefined && c !== undefined, "triangle corners");
  for (const index of remaining) {
    if (corners.includes(index)) continue;
    const q = at(outline, index);
    if ([a, b, c].some((corner) => corner.x === q.x && corner.y === q.y)) continue;
    if (cross(a, b, q) >= 0 && cross(b, c, q) >= 0 && cross(c, a, q) >= 0) return true;
  }
  return false;
}

function mergeParts(outline: readonly Point[], triangles: readonly Part[]): Part[] {
  let parts = triangles.map((part) => [...part]);
  for (let pass = 0; pass < outline.length; pass += 1) {
    const merged = mergeFirstPair(outline, parts);
    if (merged === null) break;
    parts = merged;
  }
  return parts;
}

function mergeFirstPair(outline: readonly Point[], parts: readonly Part[]): Part[] | null {
  for (let first = 0; first < parts.length; first += 1) {
    for (let second = first + 1; second < parts.length; second += 1) {
      const joined = joinAcrossDiagonal(at(parts, first), at(parts, second));
      if (joined === null) continue;
      const points = joined.map((index) => at(outline, index));
      const cleaned = normalizeFootprint(points);
      if (cleaned === null || !isValidFootprint(cleaned)) continue;
      return parts.filter((_, index) => index !== first && index !== second).concat([joined]);
    }
  }
  return null;
}

/** The polygon of both parts if they share an edge (walked in opposite directions). */
function joinAcrossDiagonal(one: Part, other: Part): Part | null {
  for (let index = 0; index < one.length; index += 1) {
    const from = at(one, index);
    const to = cyclic(one, index + 1);
    const back = other.findIndex(
      (vertex, position) => vertex === to && cyclic(other, position + 1) === from,
    );
    if (back < 0) continue;
    const joined: Part = [];
    for (let step = 0; step < one.length; step += 1) joined.push(cyclic(one, index + 1 + step));
    for (let step = 1; step < other.length - 1; step += 1)
      joined.push(cyclic(other, back + 1 + step));
    return joined;
  }
  return null;
}

function compareLowestVertex(a: readonly Point[], b: readonly Point[]): number {
  const lowest = (points: readonly Point[]): Point =>
    points.reduce((best, p) => (p.y < best.y || (p.y === best.y && p.x < best.x) ? p : best));
  const left = lowest(a);
  const right = lowest(b);
  return left.y - right.y || left.x - right.x;
}
