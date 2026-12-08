//! Bounding what a game keeps. `apply` never changes a slice it holds, it replaces it (so a
//! refused command can drop its copy of the State), and every command's events stay in the
//! State's arena: the arena grows by the garbage of each command. `compact` copies the State
//! into a fresh arena, and the owner of the old one frees it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const State = @import("state.zig").State;

/// A copy of `state` that holds nothing of the arena it was in. The caller frees that arena once
/// it is done with what lives in it: the events the last `step` returned point into it, so the
/// room sends them before it compacts. `arena` must outlive the copy.
pub fn compact(arena: Allocator, state: *const State) Allocator.Error!State {
    return copyDeep(State, arena, state.*);
}

/// `value` with every slice allocated anew in `arena`. The depth of the recursion is the nesting
/// of `T`, fixed when it compiles: a type that holds itself does not compile, and neither does
/// one with a pointer that is not a slice or a function, which has no length to copy.
fn copyDeep(comptime T: type, arena: Allocator, value: T) Allocator.Error!T {
    switch (@typeInfo(T)) {
        .void, .bool, .int, .float, .@"enum" => return value,
        .optional => |info| {
            const held = value orelse return null;
            return try copyDeep(info.child, arena, held);
        },
        .array => |info| {
            var copy: T = undefined;
            for (value, &copy) |item, *slot| slot.* = try copyDeep(info.child, arena, item);
            return copy;
        },
        .@"struct" => |info| {
            var copy: T = undefined;
            inline for (info.field_names, info.field_types) |name, Field| {
                @field(copy, name) = try copyDeep(Field, arena, @field(value, name));
            }
            return copy;
        },
        .@"union" => return copyUnion(T, arena, value),
        .pointer => |info| {
            // A function lives in the program, not in an arena: the Continuation of an ability.
            if (info.size == .one and @typeInfo(info.child) == .@"fn") return value;
            if (info.size != .slice) @compileError(@typeName(T) ++ ": only a slice can be copied");
            const copy = try arena.alloc(info.child, value.len);
            for (value, copy) |item, *slot| slot.* = try copyDeep(info.child, arena, item);
            return copy;
        },
        else => @compileError(@typeName(T) ++ ": cannot be copied"),
    }
}

fn copyUnion(comptime T: type, arena: Allocator, value: T) Allocator.Error!T {
    if (@typeInfo(T).@"union".tag_type == null) @compileError(@typeName(T) ++ ": untagged union");
    switch (value) {
        inline else => |payload, tag| {
            const copy = try copyDeep(@TypeOf(payload), arena, payload);
            return @unionInit(T, @tagName(tag), copy);
        },
    }
}

test "a copy holds the same State and none of the old arena" {
    const Mixed = struct {
        name: []const u8,
        list: []const []const u16,
        choice: ?union(enum) { number: u8, words: []const u8, none },
        pair: [2][]const u8,
    };
    var old: std.heap.ArenaAllocator = .init(std.testing.allocator);
    const held: Mixed = .{
        .name = try old.allocator().dupe(u8, "marine"),
        .list = &.{ &.{ 1, 2 }, &.{}, &.{3} },
        .choice = .{ .words = try old.allocator().dupe(u8, "abc") },
        .pair = .{ "left", "right" },
    };
    var fresh: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer fresh.deinit();
    const copy = try copyDeep(Mixed, fresh.allocator(), held);
    old.deinit();
    try std.testing.expectEqualDeep(Mixed{
        .name = "marine",
        .list = &.{ &.{ 1, 2 }, &.{}, &.{3} },
        .choice = .{ .words = "abc" },
        .pair = .{ "left", "right" },
    }, copy);
}

test "a compacted State equals the State and is stepped after the old arena is gone" {
    const game = @import("game.zig");
    const setup: @import("setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var old: std.heap.ArenaAllocator = .init(std.testing.allocator);
    const state = try game.handBuiltGame(old.allocator(), setup, .current, 42);
    var fresh: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer fresh.deinit();
    var copy = try compact(fresh.allocator(), &state);
    try std.testing.expectEqualDeep(state, copy);
    try std.testing.expectEqual(
        @import("view_hash.zig").hashView(state.public),
        @import("view_hash.zig").hashView(copy.public),
    );
    old.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    const hold: @import("command.zig").Command = .{ .hold = .{ .unit = 1 } };
    const result = try game.step(fresh.allocator(), &scratch, &copy, 0, hold);
    try std.testing.expectEqual(.unit_in_reserves, result.rejected);
}

fn heardNothing(
    _: *@import("abilities/ctx.zig").Ctx,
    _: @import("abilities/ctx.zig").AbilityResolution,
    _: u8,
) @import("abilities/ctx.zig").Ctx.Error!void {}

test "a State waiting on an ability keeps the function that hears the answer" {
    const game = @import("game.zig");
    const setup: @import("setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var old: std.heap.ArenaAllocator = .init(std.testing.allocator);
    var state = try game.handBuiltGame(old.allocator(), setup, .current, 42);
    const waiting: []const @import("resolution.zig").Resolution = &.{.{
        .waits_on_depth = 1,
        .kind = .{ .ability = .{
            .player = 0,
            .owner = .{ .unit = 1 },
            .ability = .stimpack,
            .acting_unit = 1,
            .targets = &.{},
            .resolving_floor = 0,
            .then = .{ .choice = heardNothing },
        } },
    }};
    state.resolving = waiting;
    var fresh: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer fresh.deinit();
    const copy = try compact(fresh.allocator(), &state);
    old.deinit();
    try std.testing.expectEqual(1, copy.resolving.len);
    const then = copy.resolving[0].kind.ability.then;
    try std.testing.expect(then == .choice);
    try std.testing.expect(then.choice == &heardNothing);
}

test "a failing allocator is an error, not a half-copied State" {
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var arena: std.heap.ArenaAllocator = .init(failing.allocator());
    defer arena.deinit();
    const held: []const []const u8 = &.{ "a", "b" };
    try std.testing.expectError(
        error.OutOfMemory,
        copyDeep([]const []const u8, arena.allocator(), held),
    );
}
