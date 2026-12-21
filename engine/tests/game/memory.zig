//! Game tests: what a long game keeps. `apply` never changes a slice it holds and every command's
//! events stay in the State's arena, so an arena that is never compacted grows with every
//! command. `engine.compact` into a fresh arena bounds it, and the game must not notice.

const std = @import("std");
const engine = @import("engine");
const fuzz_commands = @import("fuzz_commands.zig");
const fuzz_setup = @import("fuzz_setup.zig");
const Allocator = std.mem.Allocator;

/// Accepted commands the two games play, or until the game ends: games last about 150.
const command_count = 300;
/// Accepted commands after which the retained memory of the compacting game is first measured.
const warm_up_count = 30;
/// Guesses refused in a row before the clock runs out for the player.
const guesses_max = 24;
/// The compacting game may hold this many times what it held after the warm up. A State grows
/// with the game (events are kept on Units, Markers and Cards), so it is not a constant, and an
/// arena's capacity grows in buffers, so one more buffer can more than double a small State.
const growth_factor_max = 3;
/// The game that never compacts must have grown by more than this, or the test shows nothing.
const garbage_factor_min = 2;
/// A game that lasts well past `warm_up_count` commands.
const seed = 8;

/// One side of the two games: the State, the arena it lives in and a scratch for `step`.
const Side = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    scratch: std.heap.ArenaAllocator,
    state: engine.State,

    fn start(side: *Side, gpa: Allocator, setup: engine.Setup) !void {
        side.gpa = gpa;
        side.arena = .init(gpa);
        side.scratch = .init(gpa);
        const opening = try engine.newGame(side.arena.allocator(), setup, .current, seed);
        side.state = opening.state;
    }

    fn deinit(side: *Side) void {
        side.scratch.deinit();
        side.arena.deinit();
    }

    fn step(side: *Side, player: engine.PlayerId, command: engine.Command) !engine.StepResult {
        const arena = side.arena.allocator();
        return engine.step(arena, &side.scratch, &side.state, player, command);
    }

    /// The State in a fresh arena, and the old one freed.
    fn compact(side: *Side) !void {
        var fresh: std.heap.ArenaAllocator = .init(side.gpa);
        errdefer fresh.deinit();
        const copy = try engine.compact(fresh.allocator(), &side.state);
        try std.testing.expectEqualDeep(side.state, copy);
        // Hashed in a scratch arena of its own: this one's size is what the test measures.
        var hashing: std.heap.ArenaAllocator = .init(side.gpa);
        defer hashing.deinit();
        const before = try engine.query.hashView(hashing.allocator(), &side.state.public);
        const after = try engine.query.hashView(hashing.allocator(), &copy.public);
        try std.testing.expectEqualStrings(before, after);
        side.arena.deinit();
        side.arena = fresh;
        side.state = copy;
    }

    /// Bytes held between commands.
    fn retained(side: *const Side) usize {
        return side.arena.queryCapacity() + side.scratch.queryCapacity();
    }
};

const Pair = struct {
    kept: Side,
    compacting: Side,
    /// What a guess and a comparison of events need for one command.
    work: std.heap.ArenaAllocator,

    /// Whether `command` was accepted; both games must agree on what happened.
    fn send(pair: *Pair, player: engine.PlayerId, command: engine.Command) !bool {
        const kept = try pair.kept.step(player, command);
        const compacting = try pair.compacting.step(player, command);
        try std.testing.expectEqual(std.meta.activeTag(kept), std.meta.activeTag(compacting));
        switch (kept) {
            .rejected => |why| {
                try std.testing.expectEqual(why, compacting.rejected);
                return false;
            },
            .accepted => |events| {
                const work = pair.work.allocator();
                const left = try std.json.Stringify.valueAlloc(work, events, .{});
                const right = try std.json.Stringify.valueAlloc(work, compacting.accepted, .{});
                try std.testing.expectEqualStrings(left, right);
                // The events are sent; the room compacts after that.
                try pair.compacting.compact();
                return true;
            },
        }
    }

    /// Guesses until a command is accepted; the clock runs out when too many are refused.
    fn turn(pair: *Pair, random: std.Random) !void {
        _ = pair.work.reset(.retain_capacity);
        const guess: fuzz_commands.Guess = .{
            .arena = pair.work.allocator(),
            .random = random,
            .view = &pair.compacting.state.public,
        };
        const top = pair.compacting.state.public.decisionTop() orelse return error.NoDecision;
        for (0..guesses_max) |_| {
            if (try pair.send(top.player(), try guess.command())) return;
        }
        if (!try pair.send(top.player(), .timeout)) return error.TimeoutRefused;
    }
};

test "a compacted game keeps what it needs, and a game that never compacts does not" {
    const gpa = std.testing.allocator;
    var setup_arena: std.heap.ArenaAllocator = .init(gpa);
    defer setup_arena.deinit();
    const setup = try fuzz_setup.setupFor(setup_arena.allocator(), seed);
    var pair: Pair = .{
        .kept = undefined,
        .compacting = undefined,
        .work = .init(gpa),
    };
    defer pair.work.deinit();
    try pair.kept.start(gpa, setup);
    defer pair.kept.deinit();
    try pair.compacting.start(gpa, setup);
    defer pair.compacting.deinit();
    var prng: std.Random.DefaultPrng = .init(seed);
    var warm: struct { compacting: usize, kept: usize } = undefined;
    var played: u32 = 0;
    while (played < command_count and pair.kept.state.public.stage != .ended) {
        try pair.turn(prng.random());
        played += 1;
        if (played == warm_up_count) {
            warm = .{ .compacting = pair.compacting.retained(), .kept = pair.kept.retained() };
        }
    }
    try std.testing.expect(played > warm_up_count);
    const end_compacting = pair.compacting.retained();
    const end_kept = pair.kept.retained();
    errdefer std.debug.print(
        "retained bytes after {d} / {d} commands: compacting {d} / {d}, kept {d} / {d}\n",
        .{ warm_up_count, played, warm.compacting, end_compacting, warm.kept, end_kept },
    );
    try std.testing.expect(end_compacting <= growth_factor_max * warm.compacting);
    try std.testing.expect(end_kept > garbage_factor_min * warm.kept);
}
