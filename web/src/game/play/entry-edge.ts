// Where a Deploy comes in: the player's own Entry Edges and the spot just outside them.
import type { ContentData, UnitProfile } from "../../gen/data";
import type { Base, GameView, Segment } from "../../gen/engine";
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

/**
 * The Base a Unit's Models have in Reserves, as the engine's `baseOf` builds it: a round one,
 * or an oval or cross whose `base_diameter_mm` is its length (R-193, R-194). Its reach is
 * `baseRadius(base_diameter_mm)` for every shape, which is what `startLines` takes.
 */
export function baseOfProfile(profile: UnitProfile): Base {
  const length = baseRadius(profile.base_diameter_mm);
  const shape = profile.base_shape;
  if ("round" in shape) return { circle: { radius: length } };
  const width_mm = "oval" in shape ? shape.oval.width_mm : shape.cross.arm_width_mm;
  const radius = baseRadius(width_mm);
  const capsule = { radius, half_spine: length - radius };
  return "oval" in shape ? { oval: capsule } : { cross: capsule };
}
