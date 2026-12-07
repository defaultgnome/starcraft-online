//! A unit in play: which card it is, who owns it and where its models stand.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");

pub const Unit = struct {
    id: ids.UnitId,
    owner: ids.PlayerId,
    profile: data.UnitProfileId,
    /// False while the unit waits in Reserves.
    deployed: bool,
    models: []const Model,
};

pub const Model = struct {
    position: geometry.Point,
    base: geometry.Base,
    /// Damage taken so far; the model is removed when it reaches its Hit Points.
    damage: u8,
};
