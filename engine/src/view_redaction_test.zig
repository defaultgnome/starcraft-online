//! Redaction and the State hash.

const std = @import("std");
const engine = @import("root.zig");
const testing = std.testing;

const redact = @import("view_redaction.zig").redact;
const namesHidden = @import("view_redaction.zig").namesHidden;
const hashView = @import("view_hash.zig").hashView;

const base: engine.geometry.Base = .{ .circle = .{ .radius = 63 } };
const marine_models = [_]engine.Model{
    .{ .position = .{ .x = 500, .y = 500 }, .base = base, .damage = 0 },
};

/// Player 0 has Unit 1 in Reserves; player 1 has Unit 2 in Reserves and Unit 3 on the table.
const units = [_]engine.Unit{
    .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
    .{ .id = 2, .owner = 1, .profile = .marauder, .deployed = false, .models = &.{} },
    .{ .id = 3, .owner = 1, .profile = .marine, .deployed = true, .models = &marine_models },
};

const closed: engine.GameView = .{
    .rules_version = .current,
    .round = 1,
    .phase = .movement,
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &units,
    .decisions = &.{.{ .activation = .{ .player = 0 } }},
    .roster = .closed,
};

const viewers = [_]?engine.PlayerId{ 0, 1, null };

test "Closed Lists replaces the opponent's Reserves with a count" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const seen = try redact(arena.allocator(), closed, 0);

    try expectUnits(&.{ 1, 3 }, seen);
    try testing.expectEqual(@as(?u16, null), seen.players[0].reserves_hidden);
    try testing.expectEqual(@as(?u16, 1), seen.players[1].reserves_hidden);
}

test "a spectator sees neither player's Reserves" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const seen = try redact(arena.allocator(), closed, null);

    try expectUnits(&.{3}, seen);
    try testing.expectEqual(@as(?u16, 1), seen.players[0].reserves_hidden);
    try testing.expectEqual(@as(?u16, 1), seen.players[1].reserves_hidden);
}

test "Open Lists and an ended game hide nothing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var open = closed;
    open.roster = .open;
    var ended = closed;
    ended.stage = .ended;
    for ([_]engine.GameView{ open, ended }) |full| {
        const seen = try redact(arena.allocator(), full, null);
        try expectUnits(&.{ 1, 2, 3 }, seen);
        try testing.expectEqual(@as(?u16, null), seen.players[1].reserves_hidden);
    }
}

test "a Unit back in Reserves stays seen: the opponent already knows it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var full = closed;
    var seen = try redact(allocator, closed, 0);
    const returned: engine.Event = .{ .unit_returned_to_reserves = .{ .unit = 3 } };
    try engine.apply(allocator, &full, returned);
    try engine.apply(allocator, &seen, returned);

    try testing.expectEqualDeep(try redact(allocator, full, 0), seen);
}

test "a destroyed Unit with no Models is not hidden again" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var full = closed;
    var seen = try redact(allocator, closed, 0);
    const events = [_]engine.Event{
        .{ .unit_returned_to_reserves = .{ .unit = 3 } },
        .{ .model_removed = .{ .unit = 3, .model = 0 } },
    };
    for (events) |event| {
        try engine.apply(allocator, &full, event);
        try engine.apply(allocator, &seen, event);
    }

    try testing.expectEqualDeep(try redact(allocator, full, 0), seen);
    try expectUnits(&.{ 1, 3 }, seen);
}

test "every viewer who applies a deployment equals the redacted state after it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var deployed = units[1];
    deployed.deployed = true;
    deployed.models = &marine_models;
    const event: engine.Event = .{ .unit_deployed = deployed };
    var full = closed;
    try engine.apply(allocator, &full, event);
    for (viewers) |viewer| {
        var seen = try redact(allocator, closed, viewer);
        try engine.apply(allocator, &seen, event);
        try testing.expectEqualDeep(try redact(allocator, full, viewer), seen);
    }
}

test "a Summoned Unit takes nothing off the opponent's count of hidden Reserves" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var summoned = units[2];
    summoned.id = 4;
    summoned.summoned_by = 3;
    const event: engine.Event = .{ .unit_deployed = summoned };
    var full = closed;
    try engine.apply(allocator, &full, event);
    for (viewers) |viewer| {
        var seen = try redact(allocator, closed, viewer);
        try engine.apply(allocator, &seen, event);
        try testing.expectEqualDeep(try redact(allocator, full, viewer), seen);
    }
}

test "every viewer who applies a game's end sees what the server then shows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var state: engine.State = .{ .seed = 1, .prng = .init(1), .public = closed };
    var before: [viewers.len]engine.GameView = undefined;
    for (viewers, &before) |viewer, *seen| seen.* = try engine.view(allocator, &state, viewer);

    var scratch: std.heap.ArenaAllocator = .init(allocator);
    const result = try engine.step(allocator, &scratch, &state, 0, .concede);

    for (viewers, &before) |viewer, *seen| {
        for (result.accepted) |event| try engine.apply(allocator, seen, event);
        const server = try engine.view(allocator, &state, viewer);
        try expectUnits(&.{ 1, 2, 3 }, seen.*);
        try testing.expectEqual(hashView(server), hashView(seen.*));
    }
}

test "only a revealing event may name a hidden Unit" {
    try testing.expect(namesHidden(&closed, .{ .unit_activated = .{ .unit = 2 } }));
    try testing.expect(namesHidden(&closed, .{
        .charge_declared = .{ .unit = 3, .targets = &.{1} },
    }));
    try testing.expect(namesHidden(&closed, .{ .decision_pushed = .{
        .unit_turn = .{ .player = 1, .unit = 2, .stage = .before_action },
    } }));
    try testing.expect(!namesHidden(&closed, .{ .unit_deployed = units[1] }));
    try testing.expect(!namesHidden(&closed, .{ .unit_revealed = units[1] }));
    try testing.expect(!namesHidden(&closed, .{ .unit_activated = .{ .unit = 3 } }));
    var open = closed;
    open.roster = .open;
    try testing.expect(!namesHidden(&open, .{ .unit_activated = .{ .unit = 2 } }));
}

test "the events and the Decision of abilities name no hidden Unit unnoticed" {
    const named = [_]engine.Event{
        .{ .model_returned = .{ .unit = 2, .model = marine_models[0] } },
        .{ .unit_removed = .{ .unit = 2 } },
        .{ .next_activation_set = .{ .unit = 2 } },
        .{ .decision_pushed = .{ .ability_input = .{
            .player = 1,
            .owner = .{ .unit = 2 },
            .ability = .stimpack,
            .kind = .generic,
        } } },
    };
    for (named) |event| try testing.expect(namesHidden(&closed, event));
    try testing.expect(!namesHidden(&closed, .{ .next_activation_set = .{ .unit = null } }));
    try testing.expect(!namesHidden(&closed, .{ .card_readied = .{ .player = 1, .card = 0 } }));
}

test "view redacts the State for one player" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const state: engine.State = .{ .seed = 1, .prng = .init(1), .public = closed };

    try expectUnits(&.{ 1, 3 }, try engine.view(allocator, &state, 0));
    try expectUnits(&.{ 2, 3 }, try engine.view(allocator, &state, 1));
    try expectUnits(&.{3}, try engine.view(allocator, &state, null));
}

test "a view never carries the seed or the PRNG state" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const state: engine.State = .{ .seed = 0x5eed, .prng = .init(0x5eed), .public = closed };
    const seen = try engine.view(allocator, &state, 0);
    const json = try std.json.Stringify.valueAlloc(allocator, seen, .{});
    try testing.expect(std.mem.find(u8, json, "seed") == null);
    try testing.expect(std.mem.find(u8, json, "prng") == null);
}

test "the State hash is Wyhash, seed 0, of the view's JSON" {
    const json = try std.json.Stringify.valueAlloc(testing.allocator, closed, .{});
    defer testing.allocator.free(json);

    try testing.expectEqual(std.hash.Wyhash.hash(0, json), hashView(closed));
}

test "equal views hash alike, and one event changes the hash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var copy = closed;
    copy.units = try allocator.dupe(engine.Unit, closed.units);
    try testing.expectEqual(hashView(closed), hashView(copy));

    const marked: engine.Event = .{ .activation_marked = .{ .unit = 3, .phase = .movement } };
    try engine.apply(allocator, &copy, marked);
    try testing.expect(hashView(closed) != hashView(copy));
}

test "the wasm export's hashView of the view's JSON is the native hash in hex" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const input = try std.json.Stringify.valueAlloc(allocator, .{ .view = closed }, .{});
    const buffer = try engine.wasm_abi.hashViewJson(allocator, input);
    const hex = "{{\"ok\":\"{x:0>16}\"}}";
    const expected = try std.fmt.allocPrint(allocator, hex, .{hashView(closed)});

    try testing.expectEqualStrings(expected, buffer[engine.wasm_abi.result_header_len..]);
}

fn expectUnits(expected: []const engine.UnitId, view: engine.GameView) !void {
    try testing.expectEqual(expected.len, view.units.len);
    for (expected, view.units) |id, unit| try testing.expectEqual(id, unit.id);
}
