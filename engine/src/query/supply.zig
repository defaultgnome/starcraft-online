//! Supply in a view, from the engine's own rules (R-086).

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const supply = @import("../rules/supply.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");

pub const Error = scene.Error || error{PlayerOutOfRange};

/// Null is unlimited: the final Round, or a view with no Mission.
pub fn availableSupply(arena: Allocator, view: *const GameView, player: ids.PlayerId) Error!?i32 {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const available = supply.availableSupply(&reader, player);
    try scratch.check();
    return available;
}

/// What the side panels show of Supply, from the engine's own rules (R-086).
pub const SupplyReport = struct {
    /// The Supply Pool; null is unlimited.
    pool: ?u16,
    /// By seat.
    players: [ids.player_count]PlayerSupply,
    /// One per Unit in the view, in its order.
    units: []const UnitSupply,

    pub const PlayerSupply = struct {
        /// What the player's Units on the battlefield take from the Pool.
        fielded: u16,
        /// The Pool less `fielded`, so it may be negative; null is unlimited.
        available: ?i32,
    };

    pub const UnitSupply = struct {
        unit: ids.UnitId,
        /// The Current Supply Value: a Unit in Reserves counts its starting Models.
        current: u8,
    };
};

pub fn supplyReport(arena: Allocator, view: *const GameView) Error!SupplyReport {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const units = try arena.alloc(SupplyReport.UnitSupply, view.units.len);
    var players: [ids.player_count]SupplyReport.PlayerSupply = undefined;
    for (&players, 0..) |*entry, seat| {
        const player: ids.PlayerId = @intCast(seat);
        var fielded: u16 = 0;
        for (view.units) |unit| {
            if (unit.owner != player or !unit.onBattlefield()) continue;
            fielded += supply.poolSupply(&reader, unit.id);
        }
        entry.* = .{
            .fielded = fielded,
            .available = supply.availableSupply(&reader, player),
        };
    }
    for (view.units, units) |unit, *entry| {
        entry.* = .{ .unit = unit.id, .current = supply.currentSupply(&reader, unit.id) };
    }
    try scratch.check();
    return .{ .pool = supply.supplyPool(view), .players = players, .units = units };
}
