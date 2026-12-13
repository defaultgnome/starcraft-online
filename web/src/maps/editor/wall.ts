// A wall is drawn as one edge: the parallel edge is generated, so every wall has one width.
import { wall_width } from "../limits";
import type { Point } from "../schema";
import { at, cyclic } from "./assert";
import { signedArea2 } from "./geometry";

interface Sides {
  width: number;
  height: number;
}

/**
 * The corners of the wall along `from` to `to`: the other edge lies `wall_width` to the right of
 * the drawn one, or to the left where only that side is on the battlefield. A slanted wall can
 * stick out either way, at different ends; the side with more on the battlefield is then trimmed
 * at the edges. Corners are whole numbers, so a slanted width is out by under 1/100 inch.
 */
export function wallCorners(battlefield: Sides, from: Point, to: Point): Point[] {
  const length = Math.hypot(to.x - from.x, to.y - from.y);
  const x = Math.round(((from.y - to.y) / length) * wall_width);
  const y = Math.round(((to.x - from.x) / length) * wall_width);
  const corners = (side: 1 | -1): Point[] => [
    from,
    to,
    { x: to.x + side * x + 0, y: to.y + side * y + 0 },
    { x: from.x + side * x + 0, y: from.y + side * y + 0 },
  ];
  const [right, left] = [corners(1), corners(-1)];
  const fits = (points: Point[]) =>
    points.every(
      (p) => p.x >= 0 && p.y >= 0 && p.x <= battlefield.width && p.y <= battlefield.height,
    );
  if (fits(right)) return right;
  if (fits(left)) return left;
  const [a, b] = [trim(battlefield, right), trim(battlefield, left)];
  return Math.abs(signedArea2(a)) >= Math.abs(signedArea2(b)) ? a : b;
}

/**
 * `footprint` with the corner at `index` dragged to `to`, when it is a wall of the fixed width:
 * the end that corner belongs to moves and the rest is generated again, and `turn` is how far the
 * wall turned (radians). No corners when the wall has no length; null for any other shape.
 */
export function dragWallEnd(
  battlefield: Sides,
  footprint: readonly Point[],
  index: number,
  to: Point,
): { corners: Point[]; turn: number } | null {
  const lengths = footprint.map((a, i) => {
    const b = cyclic(footprint, i + 1);
    return Math.hypot(b.x - a.x, b.y - a.y);
  });
  const longest = lengths.indexOf(Math.max(...lengths));
  const a = at(footprint, longest);
  const b = cyclic(footprint, longest + 1);
  const u = { x: (b.x - a.x) / at(lengths, longest), y: (b.y - a.y) / at(lengths, longest) };
  // Each corner as (along the longest edge, across it into the piece).
  const local = footprint.map((p) => ({
    along: (p.x - a.x) * u.x + (p.y - a.y) * u.y,
    across: (p.y - a.y) * u.x - (p.x - a.x) * u.y,
  }));
  const widest = Math.max(...local.map((p) => p.across));
  // One unit either way is the rounding of a slanted wall.
  if (Math.abs(widest - wall_width) > 1) return null;

  const dragged = at(local, index);
  const start = Math.min(...local.map((p) => p.along));
  const end = Math.max(...local.map((p) => p.along));
  const at_start = dragged.along - start < end - dragged.along;
  const far_edge = dragged.across > wall_width / 2;
  const across = far_edge ? wall_width : 0;
  const along = at_start ? end : start;
  const kept = {
    x: Math.round(a.x + u.x * along - u.y * across) + 0,
    y: Math.round(a.y + u.y * along + u.x * across) + 0,
  };
  if (kept.x === to.x && kept.y === to.y) return { corners: [], turn: 0 };
  const from = at(footprint, index);
  const turn =
    Math.atan2(to.y - kept.y, to.x - kept.x) - Math.atan2(from.y - kept.y, from.x - kept.x);
  // The wall is to the right of the drawn edge, so the far edge runs the other way.
  const [first, second] = at_start === far_edge ? [kept, to] : [to, kept];
  return { corners: wallCorners(battlefield, first, second), turn };
}

/** `polygon` cut to the battlefield, one side at a time (Sutherland-Hodgman). */
function trim(battlefield: Sides, polygon: readonly Point[]): Point[] {
  const sides = [
    (p: Point) => p.x,
    (p: Point) => p.y,
    (p: Point) => battlefield.width - p.x,
    (p: Point) => battlefield.height - p.y,
  ];
  let kept = [...polygon];
  for (const inside of sides) {
    kept = kept.flatMap((p, i) => {
      const next = cyclic(kept, i + 1);
      const [here, there] = [inside(p), inside(next)];
      const out = here >= 0 ? [p] : [];
      if (here < 0 === there < 0) return out;
      const t = here / (here - there);
      const cut = {
        x: Math.round(p.x + (next.x - p.x) * t) + 0,
        y: Math.round(p.y + (next.y - p.y) * t) + 0,
      };
      return [...out, cut];
    });
  }
  return kept;
}
