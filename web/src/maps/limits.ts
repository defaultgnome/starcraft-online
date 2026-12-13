// The engine's limits are generated from `engine/src/geometry/limits.zig`; the rest are the
// editor's. Lengths are in 1/100 inch. The hard limits are checked by the engine when a
// battlefield loads; the editor stops a player short of them.
export {
  access_point_count_max,
  battlefield_side_max,
  effective_size_max,
  footprint_vertex_count_max,
  grass_size,
  terrain_coordinate_abs_max,
  terrain_count_max,
  terrain_stack_depth_max,
  units_per_inch,
} from "../gen/limits";

/** Soft limit: undo steps kept; the oldest is dropped. */
export const history_length_max = 100;
/** Soft limit: vertices of one drawn outline before splitting; more are refused. */
export const drawn_vertex_count_max = 64;
/** The width of every wall the editor draws: 0.25". */
export const wall_width = 25;
