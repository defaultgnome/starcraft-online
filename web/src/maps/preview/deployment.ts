// What the builder's Deployment Card choice puts on the map: one card's Zones of Influence and
// Mission Marker spots, or every spot the cards use.
import { markerPositions, type ZonesDrawn, zonesOf } from "../../game/board/zones";
import type { DeploymentCard } from "../../gen/data";
import { units_per_inch } from "../limits";

/** The choice that shows every card's Mission Markers; no card has this id. */
export const all_markers = "all_markers";

interface Sides {
  width: number;
  height: number;
}

/** Cards print positions for one battlefield size, so they mean nothing on another. */
export function cardFits(card: DeploymentCard, battlefield: Sides): boolean {
  return (
    card.battlefield_width_inches * units_per_inch === battlefield.width &&
    card.battlefield_height_inches * units_per_inch === battlefield.height
  );
}

/** `choice` is "" (nothing), `all_markers` or a card id. */
export function deploymentPreview(
  cards: readonly DeploymentCard[],
  choice: string,
  battlefield: Sides,
): ZonesDrawn | null {
  const fitting = cards.filter((card) => cardFits(card, battlefield));
  if (choice === all_markers) {
    const spots = fitting.flatMap(markerPositions);
    const unique = new Map(spots.map((spot) => [`${spot.x},${spot.y}`, spot]));
    return { zones: [], markers: [...unique.values()] };
  }
  const card = fitting.find((each) => each.id === choice);
  if (card === undefined) return null;
  return { zones: zonesOf(card, battlefield, []), markers: markerPositions(card) };
}
