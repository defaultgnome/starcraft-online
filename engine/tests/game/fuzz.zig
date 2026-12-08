//! Game tests: random games. Whatever is sent, the engine must not panic; a refused command
//! changes nothing; each viewer's events rebuild that viewer's view; and the same seed and
//! commands give the same game. A failure prints its seed:
//! `zig build fuzz -Dseed=N` plays that game alone.

const std = @import("std");
const engine = @import("engine");
const Allocator = std.mem.Allocator;
const fuzz_commands = @import("fuzz_commands.zig");
const fuzz_setup = @import("fuzz_setup.zig");
const replay_log = @import("replay_log.zig");

/// Soft limit: a game still running after this many accepted commands is reported, not failed.
pub const fuzz_command_count_max = 2000;
/// Soft limit: guesses refused in a row before the clock runs out for the player.
const guesses_max = 24;
/// How often a turn first sends nonsense from either player.
const garbage_percent = 8;
/// Bytes of each view printed on either side of where two differ.
const context_bytes = 200;
/// Games `zig build test` plays.
const test_seed_count = 20;

pub const Outcome = struct {
    /// Accepted commands.
    commands: u32,
    ended: bool,
    round: u8,
};

pub const Played = struct { replay: replay_log.Replay, outcome: Outcome };

/// Plays one game, then runs its commands again from the start. The replay lives in `arena`.
pub fn playRecorded(arena: Allocator, gpa: Allocator, seed: u64) !Played {
    const played = try record(arena, gpa, seed);
    var failed_at: usize = undefined;
    _ = replay_log.verify(arena, played.replay, &failed_at) catch |err| {
        std.debug.print("seed {d} played again differs at command {d}\n", .{ seed, failed_at });
        return err;
    };
    return played;
}

/// The seed of the game being recorded or verified, for a panic handler to print.
pub var seed_playing: ?u64 = null;

/// One game, with its properties checked as it goes. The replay lives in `arena`.
pub fn record(arena: Allocator, gpa: Allocator, seed: u64) !Played {
    seed_playing = seed;
    var game = try Game.start(arena, gpa, seed);
    defer game.step_scratch.deinit();
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var prng: std.Random.DefaultPrng = .init(seed +% 0x9e3779b97f4a7c15);
    while (game.sent.items.len < fuzz_command_count_max) {
        if (game.state.public.stage == .ended) break;
        _ = scratch.reset(.retain_capacity);
        game.turn(scratch.allocator(), prng.random()) catch |err| {
            std.debug.print("seed {d}, after {d} commands\n", .{ seed, game.sent.items.len });
            return err;
        };
    }
    return .{
        .replay = .{
            .setup = game.setup,
            .seed = seed,
            .rules_version = .current,
            .commands = game.sent.items,
            .events = game.events.items,
        },
        .outcome = .{
            .commands = @intCast(game.sent.items.len),
            .ended = game.state.public.stage == .ended,
            .round = game.state.public.round,
        },
    };
}

/// Who watches: both players and a spectator.
const viewers = [_]?engine.PlayerId{ 0, 1, null };

const Game = struct {
    arena: Allocator,
    /// What `step` builds Boards in.
    step_scratch: std.heap.ArenaAllocator,
    setup: engine.Setup,
    state: engine.State,
    /// What each viewer holds, built from the opening view and the events alone.
    seen: [viewers.len]engine.GameView,
    sent: std.ArrayList(replay_log.Sent) = .empty,
    events: std.ArrayList([]const engine.Event) = .empty,

    fn start(arena: Allocator, gpa: Allocator, seed: u64) !Game {
        const setup = try fuzz_setup.setupFor(arena, seed);
        const opening = try engine.newGame(arena, setup, .current, seed);
        var game: Game = .{
            .arena = arena,
            .step_scratch = .init(gpa),
            .setup = setup,
            .state = opening.state,
            .seen = undefined,
        };
        for (viewers, &game.seen) |viewer, *seen| {
            const view = try engine.view(arena, &game.state, viewer);
            seen.* = try replay_log.copyOf(arena, view);
        }
        return game;
    }

    /// Guesses until a command is accepted; after too many refusals the clock runs out, which
    /// must always be accepted.
    fn turn(game: *Game, scratch: Allocator, random: std.Random) !void {
        const guess: fuzz_commands.Guess = .{
            .arena = scratch,
            .random = random,
            .view = &game.state.public,
        };
        const top = game.state.public.decisionTop() orelse return error.NoDecisionPending;
        for (0..guesses_max) |_| {
            if (random.uintLessThan(u8, 100) < garbage_percent) {
                const stranger = random.uintLessThan(engine.PlayerId, engine.player_count);
                if (try game.send(stranger, try guess.garbage())) return;
            }
            if (try game.send(top.player(), try guess.command())) return;
        }
        if (!try game.send(top.player(), .timeout)) return error.TimeoutRefused;
    }

    fn resolvingSame(before: anytype, after: anytype) bool {
        if (before.len != after.len) return false;
        for (before, after) |was, now| {
            if (!sameContents(was, now)) return false;
        }
        return true;
    }

    /// `std.meta.eql`, except that a slice is as equal as its contents: an edit in place shows.
    fn sameContents(a: anytype, b: @TypeOf(a)) bool {
        const T = @TypeOf(a);
        switch (@typeInfo(T)) {
            .pointer => |info| {
                if (info.size != .slice) return a == b;
                if (a.len != b.len) return false;
                for (a, b) |left, right| {
                    if (!sameContents(left, right)) return false;
                }
                return true;
            },
            .@"struct" => |info| {
                inline for (info.field_names) |name| {
                    if (!sameContents(@field(a, name), @field(b, name))) return false;
                }
                return true;
            },
            .@"union" => |info| {
                const Tag = info.tag_type orelse return std.meta.eql(a, b);
                if (@as(Tag, a) != @as(Tag, b)) return false;
                switch (a) {
                    inline else => |payload, tag| {
                        return sameContents(payload, @field(b, @tagName(tag)));
                    },
                }
            },
            .optional => {
                const left = a orelse return b == null;
                const right = b orelse return false;
                return sameContents(left, right);
            },
            .array => {
                for (a, b) |left, right| {
                    if (!sameContents(left, right)) return false;
                }
                return true;
            },
            else => return std.meta.eql(a, b),
        }
    }

    /// Whether `command` was accepted. A command outlives the call: the replay keeps it.
    fn send(game: *Game, player: engine.PlayerId, command: engine.Command) !bool {
        const kept = try copyCommand(game.arena, command);
        const before = try engine.query.hashView(game.arena, &game.state.public);
        // A copy of each Resolution, so that a change in place shows too.
        const Held = std.meta.Child(@TypeOf(game.state.resolving));
        const resolving = try game.arena.dupe(Held, game.state.resolving);
        const prng = game.state.prng;
        const result = try engine.step(game.arena, &game.step_scratch, &game.state, player, kept);
        switch (result) {
            .rejected => {
                const after = try engine.query.hashView(game.arena, &game.state.public);
                if (!std.mem.eql(u8, after, before)) {
                    return error.RefusalChangedView;
                }
                if (!resolvingSame(resolving, game.state.resolving)) {
                    return error.RefusalChangedState;
                }
                if (!std.meta.eql(game.state.prng, prng)) return error.RefusalRolledDice;
                return false;
            },
            .accepted => |events| {
                try game.sent.append(game.arena, .{ .player = player, .command = kept });
                try game.events.append(game.arena, events);
                try game.watch(events);
                return true;
            },
        }
    }

    fn watch(game: *Game, events: []const engine.Event) !void {
        for (viewers, &game.seen) |viewer, *seen| {
            for (events) |event| try engine.apply(game.arena, seen, event);
            const held = try engine.view(game.arena, &game.state, viewer);
            const held_hash = try engine.query.hashView(game.arena, &held);
            const seen_hash = try engine.query.hashView(game.arena, seen);
            if (std.mem.eql(u8, held_hash, seen_hash)) continue;
            const server = try std.json.Stringify.valueAlloc(game.arena, held, .{});
            const client = try std.json.Stringify.valueAlloc(game.arena, seen.*, .{});
            const at = std.mem.findDiff(u8, server, client) orelse 0;
            const from = at -| context_bytes;
            std.debug.print("viewer {?d} differs\nserver: {s}\nclient: {s}\n", .{
                viewer,
                server[from..@min(server.len, at + context_bytes)],
                client[from..@min(client.len, at + context_bytes)],
            });
            return error.ViewDesync;
        }
    }
};

fn copyCommand(arena: Allocator, command: engine.Command) !engine.Command {
    const json = try std.json.Stringify.valueAlloc(arena, command, .{});
    return std.json.parseFromSliceLeaky(engine.Command, arena, json, .{
        .allocate = .alloc_always,
    });
}

// A panic or assert here names no seed, as the test runner owns the panic handler:
// `zig build fuzz` plays the same seeds from 0 and names it.
test "random games keep the engine's promises" {
    var unfinished: u32 = 0;
    for (0..test_seed_count) |seed| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const played = try playRecorded(arena.allocator(), std.testing.allocator, seed);
        if (!played.outcome.ended) unfinished += 1;
    }
    // Reported by `zig build fuzz`; here a game that never ends fails.
    try std.testing.expectEqual(0, unfinished);
}
