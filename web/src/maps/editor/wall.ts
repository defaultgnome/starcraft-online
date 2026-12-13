// A wall is drawn as one edge: the parallel edge is generated, so every wall has one width.
import { wall_width } from "../limits";
import type { Point } from "../schema";
import { addPolygon, type OpResult } from "./ops";
import type { EditorState, PieceProps } from "./state";

/**
 * The corners of the wall along `from` to `to`: the other edge lies `wall_width` to the right of
 * the drawn one, or to the left where the right is off the battlefield. A slanted wall is out by
 * under 1/100 inch, as corners are whole numbers.
 */
export function wallCorners(
  battlefield: { width: number; height: number },
  from: Point,
  to: Point,
): Point[] {
  const length = Math.hypot(to.x - from.x, to.y - from.y);
  const x = Math.round(((from.y - to.y) / length) * wall_width);
  const y = Math.round(((to.x - from.x) / length) * wall_width);
  const corners = (side: 1 | -1): Point[] => [
    from,
    to,
    { x: to.x + side * x + 0, y: to.y + side * y + 0 },
    { x: from.x + side * x + 0, y: from.y + side * y + 0 },
  ];
  const right = corners(1);
  const inside = right.every(
    (p) => p.x >= 0 && p.y >= 0 && p.x <= battlefield.width && p.y <= battlefield.height,
  );
  return inside ? right : corners(-1);
}

export function addWall(state: EditorState, from: Point, to: Point, props: PieceProps): OpResult {
  return addPolygon(state, wallCorners(state, from, to), props);
}
