//! A Setup from both players' Army Lists. The lists are checked by `newGame`, not here.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const lists = @import("lists.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const GameView = @import("game_view.zig").GameView;
const Setup = @import("setup.zig").Setup;
const Unit = @import("unit.zig").Unit;

pub const BuildError = Allocator.Error || error{
    /// More Units than there are Unit ids.
    TooManyUnits,
};

/// Every Unit starts in Reserves with no Models. Ids count up from 1, seat 0's first. The Setup
/// borrows the lists' slices.
pub fn fromLists(
    arena: Allocator,
    map: Battlefield,
    armies: [ids.player_count]lists.List,
    cards: Setup.CardChoice,
    roster: GameView.Roster,
) BuildError!Setup {
    var units: std.ArrayList(Unit) = .empty;
    for (armies, 0..) |army, owner| {
        for (army.units) |listed| {
            try units.append(arena, .{
                .id = std.math.cast(ids.UnitId, units.items.len + 1) orelse
                    return error.TooManyUnits,
                .owner = @intCast(owner),
                .profile = listed.profile,
                .deployed = false,
                .models = &.{},
                .upgrades = listed.upgrades,
                .model_count_starting = listed.models,
            });
        }
    }
    return .{
        .map = map,
        .units = units.items,
        .players = .{ .{ .list = armies[0] }, .{ .list = armies[1] } },
        .cards = cards,
        .roster = roster,
    };
}
