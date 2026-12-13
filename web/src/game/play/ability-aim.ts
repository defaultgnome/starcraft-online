// What a tap on the board names for an ability aimed at something other than a Unit.
import type { FreeEdge, Point, Segment } from "../../gen/engine";

function away({ a, b }: Segment, at: Point): number {
  const run = { x: b.x - a.x, y: b.y - a.y };
  const long = run.x * run.x + run.y * run.y;
  const along = long === 0 ? 0 : ((at.x - a.x) * run.x + (at.y - a.y) * run.y) / long;
  const kept = Math.min(1, Math.max(0, along));
  return Math.hypot(at.x - a.x - kept * run.x, at.y - a.y - kept * run.y);
}

export function nearestEdge(edges: readonly FreeEdge[], at: Point): FreeEdge | null {
  let best: FreeEdge | null = null;
  for (const edge of edges) {
    if (best === null || away(edge.line, at) < away(best.line, at)) best = edge;
  }
  return best;
}
