// The Model under a world point.
import type { Point, Unit } from "../../gen/engine";
import { baseHalfWidth, distanceToSpine, spinesOf } from "./base-shape";
import { deployedUnits } from "./battlefield";

/** World units around a base that still count as tapping it. */
export const tap_slop_world = 40;

/** World units: a base thinner than this (a Raven's arm) is still tapped as if this wide. */
export const hit_radius_min = 30;

export interface Hit {
  unit: number;
  model: number;
}

export function modelAt(units: readonly Unit[], world: Point, slop_world: number): Hit | null {
  // The hit deepest inside its Base wins (a thin arm's widened hit area must not steal a tap
  // from the Base beside it); on a tie, what is drawn on top, so the reverse draw order.
  let best: Hit | null = null;
  let best_depth = Number.POSITIVE_INFINITY;
  for (const unit of deployedUnits(units).reverse()) {
    for (let model = unit.models.length - 1; model >= 0; model--) {
      const placed = unit.models[model];
      if (placed === undefined) continue;
      // Exact to the shape: within the radius of a spine, so a long thin arm is hit along its
      // length and not in the empty corners of a circle round it.
      const half = baseHalfWidth(placed.base);
      const reach = Math.max(half, hit_radius_min) + slop_world;
      const away = Math.min(
        ...spinesOf(placed.base, placed.position, placed.facing).map((spine) =>
          distanceToSpine(world, spine),
        ),
      );
      if (away > reach || away - half >= best_depth) continue;
      best = { unit: unit.id, model };
      best_depth = away - half;
    }
  }
  return best;
}
