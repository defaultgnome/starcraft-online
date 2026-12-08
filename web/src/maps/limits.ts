// Mirrors `engine/src/geometry/limits.zig`. Lengths are in 1/100 inch. The hard limits are
// checked by the engine when a battlefield loads; the editor stops a player short of them.

/** Lengths printed in inches, as the engine counts them. */
export const units_per_inch = 100;
/** Hard limit: either side of a battlefield. */
export const battlefield_side_max = 8192;
/** Hard limit: `coordinate_abs_max` (1 << 14) less four of the largest bases (4 * 250). */
export const terrain_coordinate_abs_max = 15384;
/** Hard limit: one bit per piece in the engine's terrain mask. */
export const terrain_count_max = 64;
/** Hard limit: vertices of one footprint. */
export const footprint_vertex_count_max = 16;
/** Hard limit: access points of one piece. */
export const access_point_count_max = 4;
/** Hard limit: pieces in one stack, the bottom one included. */
export const terrain_stack_depth_max = 4;
/** Rule constant: grass is always size 2 (R-043). */
export const grass_size = 2;
/** Hard limit: the engine stores an effective size in a `u8`. */
export const effective_size_max = 255;
/** Soft limit: undo steps kept; the oldest is dropped. */
export const history_length_max = 100;
/** Soft limit: vertices of one drawn outline before splitting; more are refused. */
export const drawn_vertex_count_max = 64;
