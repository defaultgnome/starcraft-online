//! A Setup from both players' Army Lists. The lists are checked by `newGame`, not here.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const lists = @import("lists.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const GameView = @import("game_view.zig").GameView;
const Setup = @import("setup.zig").Setup;
const Unit = @import("unit.zig").Unit;

/// Every Unit starts in Reserves with no Models. Ids count up from 1, seat 0's first. The Setup
/// borrows the lists' slices.
pub fn fromLists(
    arena: Allocator,
    map: Battlefield,
    armies: [ids.player_count]lists.List,
    cards: Setup.CardChoice,
    roster: GameView.Roster,
) Allocator.Error!Setup {
    var units: std.ArrayList(Unit) = .empty;
    for (armies, 0..) |army, owner| {
        for (army.units) |listed| {
            try units.append(arena, .{
                // Wraps only for a list far past the legal size, which `newGame` refuses.
                .id = @truncate(units.items.len + 1),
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
