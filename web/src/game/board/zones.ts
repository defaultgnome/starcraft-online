// Where each Entry Edge and its Zone of Influence lie, and when the board shows them.
import type { DeploymentCard } from "../../gen/data";
import type { DraftKind, GameView, PlayerColour, Point, Segment } from "../../gen/engine";
import { units_per_inch } from "../../maps/limits";

export interface EdgeZone {
  colour: PlayerColour;
  /** The seat holding `colour`; null until Colours are set. */
  owner: number | null;
  edge: Segment;
  /** World units, as the engine's `zoneOfInfluence` box. */
  zone: { min: Point; max: Point };
}

/** What a Deployment Card puts on the board: its zones and its Mission Marker spots. */
export interface ZonesDrawn {
  zones: EdgeZone[];
  markers: Point[];
  /** Several cards at once: zones are outlines with no names, so the terrain stays readable. */
  stacked?: boolean;
}

/** `colours` are the seats' Colours, seat 0 first. */
export function zonesOf(
  card: DeploymentCard,
  battlefield: { width: number; height: number },
  colours: readonly (PlayerColour | null)[],
): EdgeZone[] {
  const { width, height } = battlefield;
  const depth = card.zone_of_influence_depth_inches * units_per_inch;
  return card.entry_edges.map(({ colour, side, from_inches, to_inches }) => {
    const from = from_inches * units_per_inch;
    const to = to_inches * units_per_inch;
    const seat = colours.indexOf(colour);
    const at = { colour, owner: seat < 0 ? null : seat };
    switch (side) {
      case "top":
        return {
          ...at,
          edge: { a: { x: from, y: 0 }, b: { x: to, y: 0 } },
          zone: { min: { x: from, y: 0 }, max: { x: to, y: depth } },
        };
      case "bottom":
        return {
          ...at,
          edge: { a: { x: from, y: height }, b: { x: to, y: height } },
          zone: { min: { x: from, y: height - depth }, max: { x: to, y: height } },
        };
      case "left":
        return {
          ...at,
          edge: { a: { x: 0, y: from }, b: { x: 0, y: to } },
          zone: { min: { x: 0, y: from }, max: { x: depth, y: to } },
        };
      default:
        return {
          ...at,
          edge: { a: { x: width, y: from }, b: { x: width, y: to } },
          zone: { min: { x: width - depth, y: from }, max: { x: width, y: to } },
        };
    }
  });
}

export function markerPositions(card: DeploymentCard): Point[] {
  return card.mission_markers.flatMap((marker) =>
    marker === null
      ? []
      : [{ x: marker.x_inches * units_per_inch, y: marker.y_inches * units_per_inch }],
  );
}

export interface ZonesContext {
  tool: boolean;
  /** The kind of the Draft decision on top, if one is. */
  draft: DraftKind | null;
  deploy_pick: boolean;
  round: number;
  own_in_reserves: boolean;
}

/** The tool on shows them always; off, only where the player is choosing or placing. */
export function zonesShown(context: ZonesContext): boolean {
  const deployment_draft =
    context.draft === "remove_deployment" || context.draft === "pick_deployment";
  return (
    context.tool ||
    deployment_draft ||
    context.deploy_pick ||
    (context.round === 1 && context.own_in_reserves)
  );
}

export function zonesDrawn(card: DeploymentCard | undefined, view: GameView): ZonesDrawn | null {
  if (card === undefined) return null;
  const colours = (view.players ?? []).map((player) => player.colour);
  return { zones: zonesOf(card, view.map, colours), markers: markerPositions(card) };
}

/** The kind of the Draft decision on top of the stack, if that is what is on top. */
export function draftOnTop(view: GameView): DraftKind | null {
  const top = view.decisions.at(-1);
  return top !== undefined && "draft_pick" in top ? top.draft_pick.kind : null;
}

/** `seat` holds a Unit that has not come onto the Battlefield yet. */
export function ownInReserves(view: GameView, seat: number | null): boolean {
  return view.units.some((unit) => unit.owner === seat && !unit.deployed && !unit.destroyed);
}
