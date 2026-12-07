//! Setting a Unit's Followers after its Leading Model has moved.
//! Not written yet: every placement is refused.

const ids = @import("../ids.zig");
const geometry = @import("../geometry.zig");
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub const PlaceOutcome = union(enum) {
    placed,
    rejected: Rejection,
};

/// `manual` names positions by follower order. Rejects everything today.
pub fn placeAll(
    exec: *Exec,
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    path: []const geometry.Point,
    rule: geometry.movement_rules.EndRule,
    manual: []const geometry.Point,
) Exec.Error!PlaceOutcome {
    _ = exec;
    _ = unit;
    _ = leader;
    _ = path;
    _ = rule;
    _ = manual;
    return .{ .rejected = .not_implemented };
}
