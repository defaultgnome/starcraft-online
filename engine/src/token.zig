//! A token set on the battlefield by an ability.

const ids = @import("ids.zig");
const geometry = @import("geometry.zig");

/// Soft limit: tokens in a game; an ability that would add one more is refused.
pub const tokens_max = 64;

pub const Token = struct {
    id: u16,
    kind: Kind,
    owner: ids.PlayerId,
    from_unit: ?ids.UnitId,
    circle: geometry.Circle,
    stay_in_play: bool = false,

    pub const Kind = enum { faction_indicator };
};
