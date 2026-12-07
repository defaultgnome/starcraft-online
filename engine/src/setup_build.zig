//! A Setup from both players' Army Lists. Today it builds no Units.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const lists = @import("lists.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const GameView = @import("game_view.zig").GameView;
const Setup = @import("setup.zig").Setup;

pub fn fromLists(
    arena: Allocator,
    map: Battlefield,
    armies: [ids.player_count]lists.List,
    cards: Setup.CardChoice,
    roster: GameView.Roster,
) Allocator.Error!Setup {
    _ = arena;
    return .{
        .map = map,
        .units = &.{},
        .players = .{ .{ .list = armies[0] }, .{ .list = armies[1] } },
        .cards = cards,
        .roster = roster,
    };
}
