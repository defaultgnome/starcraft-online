// What the preview draws, as data: shapes with a role. The canvas pass (draw-shapes.ts) maps a
// role to a palette colour, so this file is testable without a canvas.
import type { ClearanceObstacles, LineOfSight } from "../../gen/engine";
import { containsPoint, cross } from "../editor/geometry";
import type { EditorState } from "../editor/state";
import type { Point } from "../schema";
import type { Sight } from "./model";

export type ShapeRole =
  | "closure"
  | "edge"
  | "portal_usable"
  | "portal_unusable"
  | "wall"
  | "sight_clear"
  | "sight_blocked"
  | "cover"
  | "blocker"
  | "viewpoint";

export type Shape =
  | { kind: "line"; role: ShapeRole; a: Point; b: Point }
  | { kind: "outline"; role: ShapeRole; points: Point[] }
  | { kind: "disc"; role: ShapeRole; centre: Point; radius: number };

export type ClearanceSize = "small" | "large";

/** Blocking walls, solid edges, access points and closures the engine uses for one size. */
export function clearanceShapes(
  state: EditorState,
  result: ClearanceObstacles,
  size: ClearanceSize,
): Shape[] {
  const clearance = result[size];
  const shapes: Shape[] = [];
  for (const index of result.walls) shapes.push(outlineOf(state, index, "wall"));
  for (const edge of clearance.edges) shapes.push({ kind: "line", role: "edge", ...edge.segment });
  for (const portal of clearance.portals) {
    const role = portal.usable ? "portal_usable" : "portal_unusable";
    shapes.push({ kind: "line", role, ...portal.segment });
  }
  for (const closure of clearance.closures) {
    shapes.push({ kind: "line", role: "closure", ...closure });
  }
  return shapes;
}

/** Cover pieces (neutral), the ones the line crosses when blocked (red), the line, both points. */
export function sightShapes(state: EditorState, sight: Sight, result: LineOfSight): Shape[] {
  const shapes: Shape[] = [];
  for (const index of result.blockers) shapes.push(outlineOf(state, index, "cover"));
  if (!result.visible) {
    for (const index of onLine(state, sight, result.blockers)) {
      shapes.push(outlineOf(state, index, "blocker"));
    }
  }
  const line = result.line ?? { a: sight.a, b: sight.b };
  const role = result.visible ? "sight_clear" : "sight_blocked";
  shapes.push({ kind: "line", role, a: line.a, b: line.b });
  for (const centre of [sight.a, sight.b]) {
    shapes.push({ kind: "disc", role: "viewpoint", centre, radius: sight.radius });
  }
  return shapes;
}

/** The engine names pieces by file index, which is the editor's piece order. */
function outlineOf(state: EditorState, index: number, role: ShapeRole): Shape {
  return { kind: "outline", role, points: state.pieces[index]?.footprint ?? [] };
}

/**
 * The engine lists every piece whose cover applies to the pair; mark the ones the centre line
 * runs through, or all of them when it runs through none (wide bases see around corners).
 */
function onLine(state: EditorState, sight: Sight, blockers: readonly number[]): number[] {
  const crossed = blockers.filter((index) => {
    const footprint = state.pieces[index]?.footprint ?? [];
    return segmentTouches(footprint, sight.a, sight.b);
  });
  return crossed.length > 0 ? crossed : [...blockers];
}

function segmentTouches(footprint: readonly Point[], a: Point, b: Point): boolean {
  if (footprint.length === 0) return false;
  if (containsPoint(footprint, a) || containsPoint(footprint, b)) return true;
  return footprint.some((p, i) => {
    const q = footprint[(i + 1) % footprint.length] ?? p;
    const straddles = cross(a, b, p) * cross(a, b, q) <= 0;
    return straddles && cross(p, q, a) * cross(p, q, b) <= 0;
  });
}
