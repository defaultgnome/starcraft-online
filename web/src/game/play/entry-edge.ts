// Where a Deploy comes in: the player's own Entry Edges and the spot just outside them.
import type { ContentData } from "../../gen/data";
import type { GameView, Point, Segment } from "../../gen/engine";
import { units_per_inch } from "../../maps/limits";

/** The seat's Entry Edge stretches, as the engine's `entryStretch` lays them. */
export function ownEntryStretches(view: GameView, content: ContentData, seat: number): Segment[] {
  const card = content.deployment_cards.find((other) => other.id === view.deployment);
  const colour = view.players[seat]?.colour ?? null;
  if (card === undefined || colour === null) return [];
  const { width, height } = view.map;
  return card.entry_edges
    .filter((edge) => edge.colour === colour)
    .map(({ side, from_inches, to_inches }) => {
      const from = from_inches * units_per_inch;
      const to = to_inches * units_per_inch;
      if (side === "top" || side === "bottom") {
        const y = side === "top" ? 0 : height;
        return { a: { x: from, y }, b: { x: to, y } };
      }
      const x = side === "left" ? 0 : width;
      return { a: { x, y: from }, b: { x, y: to } };
    });
}

/**
 * Where a Base of `radius` starts a Deploy to `to`: touching the nearest stretch from outside, as
 * the engine's `entryAlong` asks (R-033).
 */
export function deployFrom(stretches: Segment[], radius: number, to: Point): Point | null {
  let best: { from: Point; distance: number } | null = null;
  for (const { a, b } of stretches) {
    const near = {
      x: Math.min(Math.max(to.x, a.x), b.x),
      y: Math.min(Math.max(to.y, a.y), b.y),
    };
    const distance = Math.hypot(to.x - near.x, to.y - near.y);
    if (best !== null && best.distance <= distance) continue;
    const across = a.y === b.y;
    const line = across ? a.y : a.x;
    const outside = line === 0 ? -radius : line + radius;
    const from = across ? { x: near.x, y: outside } : { x: outside, y: near.y };
    best = { from, distance };
  }
  return best?.from ?? null;
}

/** The engine's `baseRadiusFromMillimetres`: a Unit in Reserves has no Model to read it from. */
export function baseRadius(diameter_mm: number): number {
  return Math.floor((diameter_mm * 500 + 127) / 254);
}
