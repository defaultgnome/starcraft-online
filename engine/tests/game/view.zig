//! Game tests: redaction and the State hash.

const std = @import("std");
const engine = @import("engine");
const testing = std.testing;

const redact = engine.view_redaction.redact;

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
    .decisions = &.{},
    .roster = .closed,
};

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
    const a = arena.allocator();
    var full = closed;
    var seen = try redact(a, closed, 0);
    const returned: engine.Event = .{ .unit_returned_to_reserves = .{ .unit = 3 } };
    try engine.apply(a, &full, returned);
    try engine.apply(a, &seen, returned);

    try testing.expectEqualDeep(try redact(a, full, 0), seen);
}

test "a redacted view that applies a deployment equals the redacted state after it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var full = closed;
    var seen = try redact(a, closed, 0);
    var deployed = units[1];
    deployed.deployed = true;
    deployed.models = &marine_models;
    const event: engine.Event = .{ .unit_deployed = deployed };
    try engine.apply(a, &full, event);
    try engine.apply(a, &seen, event);

    try testing.expectEqualDeep(try redact(a, full, 0), seen);
    try expectUnits(&.{ 1, 2, 3 }, seen);
}

test "only a deployment may name a Unit the opponent has not seen" {
    const namesHidden = engine.view_redaction.namesHidden;
    try testing.expect(namesHidden(&closed, .{ .unit_activated = .{ .unit = 2 } }));
    try testing.expect(namesHidden(&closed, .{
        .charge_declared = .{ .unit = 3, .targets = &.{1} },
    }));
    try testing.expect(namesHidden(&closed, .{ .decision_pushed = .{
        .unit_turn = .{ .player = 1, .unit = 2, .stage = .before_action },
    } }));
    try testing.expect(!namesHidden(&closed, .{ .unit_deployed = units[1] }));
    try testing.expect(!namesHidden(&closed, .{ .unit_activated = .{ .unit = 3 } }));
    var open = closed;
    open.roster = .open;
    try testing.expect(!namesHidden(&open, .{ .unit_activated = .{ .unit = 2 } }));
}

test "view redacts the State for one player" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const state: engine.State = .{ .seed = 1, .prng = .init(1), .public = closed };

    try expectUnits(&.{ 1, 3 }, try engine.view(a, &state, 0));
    try expectUnits(&.{ 2, 3 }, try engine.view(a, &state, 1));
    try expectUnits(&.{3}, try engine.view(a, &state, null));
}

const hashView = engine.view_hash.hashView;

test "the State hash is Wyhash, seed 0, of the view's JSON" {
    const json = try std.json.Stringify.valueAlloc(testing.allocator, closed, .{});
    defer testing.allocator.free(json);

    try testing.expectEqual(std.hash.Wyhash.hash(0, json), hashView(closed));
}

test "equal views hash alike, and one event changes the hash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var copy = closed;
    copy.units = try a.dupe(engine.Unit, closed.units);
    try testing.expectEqual(hashView(closed), hashView(copy));

    try engine.apply(a, &copy, .{ .activation_marked = .{ .unit = 3, .phase = .movement } });
    try testing.expect(hashView(closed) != hashView(copy));
}

test "wasm's hashView of the view's JSON is the native hash in hex" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const input = try std.json.Stringify.valueAlloc(a, .{ .view = closed }, .{});
    const buffer = try engine.wasm_abi.hashViewJson(a, input);
    const expected = try std.fmt.allocPrint(a, "{{\"ok\":\"{x:0>16}\"}}", .{hashView(closed)});

    try testing.expectEqualStrings(expected, buffer[engine.wasm_abi.result_header_len..]);
}

fn expectUnits(expected: []const engine.UnitId, view: engine.GameView) !void {
    try testing.expectEqual(expected.len, view.units.len);
    for (expected, view.units) |id, unit| try testing.expectEqual(id, unit.id);
}
