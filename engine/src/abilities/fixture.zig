//! Tests only: a State, an Exec over it and a Ctx, built from a `Setup`. Ability files may not
//! touch `Exec` (`authoring_test.zig`), so their tests get a Ctx from here.

const std = @import("std");
const ids = @import("../ids.zig");
const data = @import("data");
const game = @import("../game.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Setup = @import("../setup.zig").Setup;
const State = @import("../state.zig").State;

pub const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// A game of the current rules built from `setup`. `deinit` frees everything.
    pub fn init(fixture: *Fixture, setup: Setup) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        fixture.state = try game.handBuiltGame(arena, setup, .current, 42);
        fixture.exec = Exec.init(arena, &fixture.state);
    }

    pub fn deinit(fixture: *Fixture) void {
        fixture.arena.deinit();
    }

    /// A Reader of the State as it is now.
    pub fn reader(fixture: *Fixture) Reader {
        return fixture.exec.reader();
    }

    /// After a test changes the State by hand: the Boards cached no longer fit it.
    pub fn changed(fixture: *Fixture) void {
        fixture.exec.scratch.forget();
    }

    /// As an ability of `player` being used would have one.
    pub fn ctxOf(fixture: *Fixture, player: ids.PlayerId, ability: data.AbilityId) Ctx {
        return .{
            .exec = &fixture.exec,
            .reader = fixture.exec.reader(),
            .player = player,
            .ability = ability,
            .resolving_floor = @intCast(fixture.state.resolving.len),
        };
    }
};
