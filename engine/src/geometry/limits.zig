//! Named limits and rule distances of the geometry. Lengths are in 1/100 inch.

/// Lengths printed in inches, as the engine counts them.
pub const units_per_inch = 100;
/// Hard limit: 163.84 inches. Keeps every product of the geometry in `i64`.
pub const coordinate_abs_max: i32 = 1 << 14;
/// Hard limit on terrain coordinates, checked at load: leaves room to grow a footprint by two
/// bases and stay within `coordinate_abs_max`.
pub const terrain_coordinate_abs_max: i32 = coordinate_abs_max - 4 * base_radius_max;
/// Hard limit, checked at load: either side of a battlefield.
pub const battlefield_side_max: i32 = 1 << 13;
/// Hard limit, checked at load: one bit per piece in `TerrainMask`.
pub const terrain_count_max = 64;
/// Hard limit, checked at load.
pub const footprint_vertex_count_max = 16;
/// Hard limit, checked at load, per terrain piece.
pub const access_point_count_max = 4;
/// Hard limit, checked at load: pieces in one stack, the bottom one included.
pub const terrain_stack_depth_max = 4;
/// Hard limit, checked at load: a stack's effective size, which the geometry keeps in a `u8`.
pub const effective_size_max: u8 = 255;
/// Hard limit: a 152 mm base. The data's largest is 150 mm.
pub const base_radius_max: i32 = 300;
/// Hard limit, checked when a token is added: a token's radius, as large as the largest Base.
pub const token_radius_max: i32 = base_radius_max;
/// Hard limit: the data's largest Unit has 18 Models.
pub const unit_model_count_max = 32;
/// Hard limit: Models on the battlefield. `newGame` refuses armies that could pass it; two
/// 2000 Mineral lists field at most about 400.
pub const board_model_count_max = 512;
/// Hard limit: Units in a game; no Unit is without a Model, so the Model limit bounds it.
pub const unit_count_max = board_model_count_max;
/// Soft limit: waypoints a player draws in one move; more are refused.
pub const waypoint_count_max = 32;
/// Rule constant: the step of every grid search for a legal spot, 0.25 inch.
pub const grid_step_hundredths: i32 = 25;
/// Hard limit on a distance asked of a query.
pub const distance_query_max: i32 = 1 << 13;
/// Hard limit: line of sight sample points per base. The most is a cross of radius 128 and half
/// spine 172 (reach `base_radius_max`): per arm, two half circles of 33 and two sides of 12.
pub const sample_count_max = 180;
/// Hard limit: path nodes per access point.
pub const portal_node_count_max = 16;
/// Soft limit: nodes in one path search; a move beyond it is refused.
pub const path_node_count_max = 4096;

/// Rule constant: the widest gap that still counts as base-to-base contact (R-024).
pub const base_contact_gap_max: i32 = 2;
/// Rule constant.
pub const engagement_range: i32 = 100;
/// Rule constant; abilities pass their own distance.
pub const coherency_distance: i32 = 300;
/// Rule constant.
pub const close_quarters_distance: i32 = 300;
/// Rule constant: "within 1 inch" for Direct Cover and the Dead Zone.
pub const cover_distance: i32 = 100;
/// Rule constant: Gap Clearance of Size 2 and below.
pub const gap_clearance_small: i32 = 100;
/// Rule constant: Gap Clearance of Size 3 and above.
pub const gap_clearance_large: i32 = 300;
/// Rule constant: the least Size that moves across a Force Field or Force Wall, removing it.
pub const force_field_crossing_size_min: u8 = 3;
/// Rule constant, checked at load: Grass is always Size 2 (R-043, rules Part 11).
pub const grass_size: u8 = 2;
/// Rule constant: a 32 mm Mission Marker.
pub const marker_radius: i32 = 63;
