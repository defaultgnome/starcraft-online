// What of a GameView is on the board, and in what order it is drawn.
import type { GameView, MissionMarker, Point, Terrain, TerrainKind, Unit } from "../../gen/engine";
import { terrain_stack_depth_max } from "../../gen/limits";
import { containsPoint } from "../../maps/editor/geometry";

export interface PlacedTerrain {
  index: number;
  terrain: Terrain;
  /** Its own Size plus that of everything under it. */
  size: number;
}

/** What `stackSize` walks: a piece's own Size and the key of the piece it stands on. */
export interface Stacked<Key> {
  size: number;
  on: Key | null;
}

export interface HoveredTerrain {
  kind: TerrainKind;
  size: number;
  effective_size: number;
}

/**
 * Its own Size plus that of everything under it, walked as the engine's load check does: at
 * most `terrain_stack_depth_max` pieces, stopping at a missing one. The game board and the map
 * editor both ask here.
 */
export function stackSize<Key>(start: Key, pieceAt: (key: Key) => Stacked<Key> | undefined) {
  let size = 0;
  let next: Key | null = start;
  for (let depth = 0; depth < terrain_stack_depth_max && next !== null; depth++) {
    const piece = pieceAt(next);
    if (piece === undefined) break;
    size += piece.size;
    next = piece.on;
  }
  return size;
}

export function effectiveSize(terrain: readonly Terrain[], index: number): number {
  return stackSize(index, (at) => terrain[at]);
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

/** The piece a player sees at `point`: the one with the greatest Effective Size there. */
export function terrainAt(
  terrain: readonly Terrain[],
  removed: readonly number[],
  point: Point,
): HoveredTerrain | null {
  const top = terrainInDrawOrder(terrain, removed)
    .reverse()
    .find((placed) => containsPoint(placed.terrain.footprint, point));
  if (top === undefined) return null;
  return { kind: top.terrain.kind, size: top.terrain.size, effective_size: top.size };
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
