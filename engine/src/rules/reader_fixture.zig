//! The Reader a test of the rules asks through: two Units of one kind on an empty map. Only test
//! blocks import it.

const std = @import("std");
const data = @import("data");
const GameView = @import("../game_view.zig").GameView;
const ids = @import("../ids.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("../query/Scratch.zig");
const player_file = @import("../player.zig");
const unit_file = @import("../unit.zig");
const Unit = unit_file.Unit;

pub const Fixture = struct {
    units: [2]Unit,
    view: @import("../game_view.zig").GameView,
    arena: std.heap.ArenaAllocator,
    scratch: @import("../query/Scratch.zig"),
    /// The one card `seat` gives a player: the view points at it, so keep the Fixture in place.
    seated: [1]player_file.CardState,

    pub const models: [3]@import("../unit.zig").Model = @splat(.{
        .position = .{ .x = 100, .y = 100 },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    });

    pub fn init(fixture: *Fixture, profile: data.UnitProfileId) void {
        const unit: Unit = .{
            .id = 1,
            .owner = 0,
            .profile = profile,
            .deployed = true,
            .models = &models,
        };
        fixture.units = .{ unit, unit };
        fixture.units[1].id = 2;
        fixture.arena = .init(std.testing.allocator);
        fixture.view = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &fixture.units,
            .decisions = &.{},
        };
    }

    /// Gives the player this card as their whole hand.
    pub fn seat(fixture: *Fixture, player: ids.PlayerId, card: player_file.CardRef) void {
        fixture.seated = .{.{ .card = card }};
        fixture.view.players[player].cards = &fixture.seated;
    }

    pub fn reader(fixture: *Fixture) Reader {
        fixture.scratch = .{ .arena = fixture.arena.allocator() };
        return .{
            .view = &fixture.view,
            .arena = fixture.arena.allocator(),
            .scratch = &fixture.scratch,
        };
    }
};
