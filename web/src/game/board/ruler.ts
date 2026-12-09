// The plain ruler: integer world units, as the engine measures.
import type { Point } from "../../gen/engine";
import { units_per_inch } from "../../maps/limits";

/** The straight line between two integer points, rounded down. */
export function rulerLength(a: Point, b: Point): number {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const square = dx * dx + dy * dy;
  // `sqrt` is off by at most one near a perfect square.
  let root = Math.floor(Math.sqrt(square));
  if (root * root > square) root -= 1;
  if ((root + 1) * (root + 1) <= square) root += 1;
  return root;
}

export function inchLabel(length: number): string {
  const rest = String(length % units_per_inch).padStart(2, "0");
  return `${Math.floor(length / units_per_inch)}.${rest}"`;
}
