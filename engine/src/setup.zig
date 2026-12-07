//! What a game starts from: the agreed map and both players' units, all in Reserves.

const Battlefield = @import("battlefield.zig").Battlefield;
const Unit = @import("unit.zig").Unit;

pub const Setup = struct {
    map: Battlefield,
    units: []const Unit,
};
