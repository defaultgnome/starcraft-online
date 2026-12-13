// Which maps a table offers. A game's map must be the size its Deployment Cards print.
import type { EngagementScale, Limits } from "../../gen/api";
import type { ContentMap, DeploymentCard, MapId } from "../../gen/data";
import { units_per_inch } from "../../maps/limits";

type Size = Pick<ContentMap, "width" | "height">;
type CardSize = Pick<
  DeploymentCard,
  "engagement_scale" | "battlefield_width_inches" | "battlefield_height_inches"
>;

/** The maps of the table's Engagement Scale, or, at a Custom table, all. */
export function mapsFor<M extends Size>(
  maps: readonly M[],
  cards: readonly CardSize[],
  limits: Limits,
): M[] {
  if ("custom" in limits) return [...maps];
  const sizes = cards.filter((card) => card.engagement_scale === limits.scale);
  return maps.filter((map) =>
    sizes.some(
      (card) =>
        card.battlefield_width_inches * units_per_inch === map.width &&
        card.battlefield_height_inches * units_per_inch === map.height,
    ),
  );
}

/** The Engagement Scale of a map: the scale of the Deployment Cards that print its size. */
export function mapScale(map: Size, cards: readonly CardSize[]): EngagementScale | null {
  const card = cards.find(
    (each) =>
      each.battlefield_width_inches * units_per_inch === map.width &&
      each.battlefield_height_inches * units_per_inch === map.height,
  );
  return card?.engagement_scale ?? null;
}

/** The table's map once `offered` is what it can choose from; with none, it stays. */
export function mapAfter(current: MapId, offered: readonly { id: MapId }[]): MapId {
  if (offered.some((map) => map.id === current)) return current;
  return offered[0]?.id ?? current;
}

export function sizeLabel(map: Size): string {
  return `${map.width / units_per_inch}″ × ${map.height / units_per_inch}″`;
}
