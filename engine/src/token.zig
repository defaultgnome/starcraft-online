//! A token set on the battlefield by an ability.

const data = @import("data");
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
    /// DISPLACEMENT: a move may end overlapping it.
    displacement: bool = false,
    /// Stays when the Unit that made it is Destroyed.
    survives_destruction: bool = false,
    /// The ability that placed it. Its aura is asked of the token while it lies there.
    ability: ?data.AbilityId = null,

    /// What a token is set as: `Ctx.addToken` gives it its id and its ability.
    pub const New = struct {
        kind: Kind,
        owner: ids.PlayerId,
        from_unit: ?ids.UnitId,
        circle: geometry.Circle,
        stay_in_play: bool = false,
        displacement: bool = false,
        survives_destruction: bool = false,
    };

    pub const Kind = enum {
        faction_indicator,
        creep_tumor,
        shade,
        corrosive_bile,
        force_field,
        force_wall,
        dark_swarm,
        psionic_storm,
        bile_bomb,
        ravager_burrow,
        fire_wall,
    };
};
