// Where a Deploy comes in: the player's own Entry Edges and the spot just outside them.
import type { ContentData } from "../../gen/data";
import type { GameView, Segment } from "../../gen/engine";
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
 * The lines a Leading Model of `radius` starts a Deploy on: each stretch moved out until a Base
 * touches it from outside, as the engine's `entryAlong` asks (R-033).
 */
export function startLines(stretches: Segment[], radius: number): Segment[] {
  return stretches.map(({ a, b }) => {
    if (a.y === b.y) {
      const y = a.y === 0 ? -radius : a.y + radius;
      return { a: { x: a.x, y }, b: { x: b.x, y } };
    }
    const x = a.x === 0 ? -radius : a.x + radius;
    return { a: { x, y: a.y }, b: { x, y: b.y } };
  });
}

/** The engine's `baseRadiusFromMillimetres`: a Unit in Reserves has no Model to read it from. */
export function baseRadius(diameter_mm: number): number {
  return Math.floor((diameter_mm * 500 + 127) / 254);
}
