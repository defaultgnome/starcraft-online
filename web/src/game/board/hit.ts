// The Model under a world point.
import type { Point, Unit } from "../../gen/engine";
import { baseReach, deployedUnits } from "./battlefield";

/** World units around a base that still count as tapping it. */
export const tap_slop_world = 40;

export interface Hit {
  unit: number;
  model: number;
}

export function modelAt(units: readonly Unit[], world: Point, slop_world: number): Hit | null {
  // Reverse draw order: what is on top wins.
  for (const unit of deployedUnits(units).reverse()) {
    for (let model = unit.models.length - 1; model >= 0; model--) {
      const placed = unit.models[model];
      if (placed === undefined) continue;
      const reach = baseReach(placed.base) + slop_world;
      const distance = Math.hypot(world.x - placed.position.x, world.y - placed.position.y);
      if (distance <= reach) return { unit: unit.id, model };
    }
  }
  return null;
}
