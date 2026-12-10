// What of a GameView is on the board, and in what order it is drawn.
import type { Base, GameView, MissionMarker, Terrain, Unit } from "../../gen/engine";

/** Centre to the farthest point of a Base, whichever way it faces. Ovals and crosses are drawn
 * and hit as round Bases of this radius for now. */
export function baseReach(base: Base): number {
  if ("circle" in base) return base.circle.radius;
  const capsule = "oval" in base ? base.oval : base.cross;
  return capsule.radius + capsule.half_spine;
}

export interface PlacedTerrain {
  index: number;
  terrain: Terrain;
  /** Its own Size plus that of everything under it. */
  size: number;
}

export function effectiveSize(terrain: readonly Terrain[], index: number): number {
  let size = 0;
  let next: number | null = index;
  for (let depth = 0; next !== null; depth++) {
    if (depth >= terrain.length) throw new Error("Terrain is stacked in a circle.");
    const piece: Terrain | undefined = terrain[next];
    if (piece === undefined) throw new Error("Terrain stands on a missing piece.");
    size += piece.size;
    next = piece.on;
  }
  return size;
}

/** Lowest first, so what stands on top is drawn on top. */
export function terrainInDrawOrder(
  terrain: readonly Terrain[],
  removed: readonly number[],
): PlacedTerrain[] {
  return terrain
    .map((piece, index) => ({ index, terrain: piece, size: effectiveSize(terrain, index) }))
    .filter((placed) => !removed.includes(placed.index))
    .sort((a, b) => a.size - b.size);
}

export function deployedUnits(units: readonly Unit[]): Unit[] {
  return units.filter((unit) => unit.deployed && !unit.destroyed && unit.models.length > 0);
}

/** The Units a player can pick: those on the board and those in Reserves. */
export function selectableUnits(units: readonly Unit[]): Unit[] {
  return units.filter((unit) => !unit.destroyed && (!unit.deployed || unit.models.length > 0));
}

/** The Deployment Card places the Mission Markers: until it is set they have no position. */
export function markersShown(view: GameView): MissionMarker[] {
  if (view.deployment === null) return [];
  return (view.markers ?? []).filter((marker) => marker.on_battlefield);
}
