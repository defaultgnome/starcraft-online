//! A Mission Marker on the battlefield (rules 8.9.1).

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");

pub const MissionMarker = struct {
    /// Centre; its radius is `geometry.limits.marker_radius`.
    position: geometry.Point = .{ .x = 0, .y = 0 },
    /// False for a Marker the Deployment Card lacks, one carried, and one Supply Drop scored.
    on_battlefield: bool = true,
    activated: bool = true,
    /// Sticky (8.9.1).
    controller: ?ids.PlayerId = null,
    /// For "gained this Round".
    controller_round_start: ?ids.PlayerId = null,
    /// Supply Drop.
    activated_round: u8 = 0,
    /// Fire in the Sky.
    sabotage_level: u8 = 1,
};

/// Where a Deployment Card prints a marker.
pub fn printedPosition(printed: data.DeploymentCard.Position) geometry.Point {
    return .{
        .x = @as(i32, printed.x_inches) * geometry.limits.units_per_inch,
        .y = @as(i32, printed.y_inches) * geometry.limits.units_per_inch,
    };
}
