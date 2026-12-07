//! Named limits and rule distances of the geometry. Lengths are in 1/100 inch.

/// Hard limit: 163.84 inches, beyond any table. Keeps every product of the geometry in `i64`.
pub const coordinate_abs_max: i32 = 1 << 14;
/// Load check: either side of a battlefield.
pub const battlefield_side_max: i32 = 1 << 13;
/// Load check: one bit per piece in `TerrainMask`.
pub const terrain_count_max = 64;
/// Load check.
pub const footprint_vertex_count_max = 16;
/// Load check, per terrain piece.
pub const access_point_count_max = 4;
/// Load check: pieces in one stack, the bottom one included.
pub const terrain_stack_depth_max = 4;
/// Hard limit: a 127 mm base. The data's largest is 50 mm.
pub const base_radius_max: i32 = 250;
/// Hard limit: the data's largest Unit has 18 Models.
pub const unit_model_count_max = 32;
/// Hard limit: Models on the battlefield.
pub const board_model_count_max = 256;
/// Soft limit: a command with more waypoints is rejected.
pub const waypoint_count_max = 8;
/// Hard limit on a distance asked of a query.
pub const distance_query_max: i32 = 1 << 13;
/// Hard limit: line of sight sample points per base.
pub const sample_count_max = 64;
/// Hard limit: path nodes per access point.
pub const portal_node_count_max = 16;
/// Soft limit: a path search needing more nodes is rejected as too complex.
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
/// Rule constant: a 32 mm Mission Marker.
pub const marker_radius: i32 = 63;
