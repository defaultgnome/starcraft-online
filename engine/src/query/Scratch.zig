//! Working memory for reading a game: the Board of a view, built once and kept until the view
//! changes. The owner resets `arena` when it is done with everything built in it; the Boards
//! built here are valid until then. Whatever must outlive the owner's reset is not allocated
//! here (`Reader.arena`).
//!
//! A reader's geometry questions cannot fail (`Reader.loadBoard`), so running out of memory is
//! not returned from them: it is kept in `failure` and the question is answered on a Board with
//! no Models. No rule indexes `Board.bodies` by Model index (a Body is found by search), so an
//! empty Board answers "nothing there" and cannot go out of bounds. Whoever owns the Scratch calls
//! `check` before it trusts any answer.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const scene = @import("scene.zig");
const token_file = @import("../token.zig");
const GameView = @import("../game_view.zig").GameView;
const Unit = @import("../unit.zig").Unit;

const Scratch = @This();

/// Working memory; its owner resets it.
arena: Allocator,
/// The Board last built, with what it was built from.
built: ?Built = null,
/// What `board` answers with once memory ran out: the terrain and no Models.
fallback: geometry.Board = undefined,
failure: ?Allocator.Error = null,

/// `apply` replaces a slice whenever it changes it, so the same pointer and length mean the same
/// contents. A hand-built view that is changed in place needs `forget`.
const Built = struct {
    view: *const GameView,
    units: []const Unit,
    tokens: []const token_file.Token,
    removed_terrain: []const ids.TerrainId,
    board: *const geometry.Board,

    fn matches(built: Built, view: *const GameView) bool {
        return built.view == view and
            sameSlice(Unit, built.units, view.units) and
            sameSlice(token_file.Token, built.tokens, view.tokens) and
            sameSlice(ids.TerrainId, built.removed_terrain, view.removed_terrain);
    }
};

/// The view as a Board. A Board built earlier stays valid, so whoever holds one across a change
/// to the view sees what it saw. Fails as `scene.load` does, and caches only what loaded.
pub fn boardOf(scratch: *Scratch, view: *const GameView) scene.Error!*const geometry.Board {
    if (scratch.built) |built| {
        if (built.matches(view)) return built.board;
    }
    const loaded = try scene.load(scratch.arena, view);
    scratch.built = .{
        .view = view,
        .units = view.units,
        .tokens = view.tokens,
        .removed_terrain = view.removed_terrain,
        .board = loaded,
    };
    return loaded;
}

/// `boardOf` for a view the caller has checked loads. Out of memory is `failure`, not an error.
pub fn board(scratch: *Scratch, view: *const GameView) *const geometry.Board {
    return scratch.boardOf(view) catch |err| switch (err) {
        error.OutOfMemory => {
            scratch.failure = error.OutOfMemory;
            scratch.fallback = .init(&view.map, view.present(), &.{});
            return &scratch.fallback;
        },
        else => @panic("scratch: the view does not load as a board"),
    };
}

/// Drops the cached Board (not its memory), for a view changed where the Scratch cannot see it.
pub fn forget(scratch: *Scratch) void {
    scratch.built = null;
}

pub fn check(scratch: *const Scratch) Allocator.Error!void {
    if (scratch.failure) |err| return err;
}

fn sameSlice(comptime T: type, a: []const T, b: []const T) bool {
    return a.ptr == b.ptr and a.len == b.len;
}

const test_model: @import("../unit.zig").Model = .{
    .position = .{ .x = 500, .y = 500 },
    .base = .{ .circle = .{ .radius = 63 } },
    .damage = 0,
};

fn testView(units: []const Unit) GameView {
    return .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = units,
        .decisions = &.{},
    };
}

fn testUnit(id: ids.UnitId) Unit {
    return .{
        .id = id,
        .owner = 0,
        .profile = .marine,
        .deployed = true,
        .models = &.{test_model},
    };
}

test "the Board is built once for the same view and slices" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: Scratch = .{ .arena = arena.allocator() };
    const view = testView(&.{testUnit(1)});
    const first = try scratch.boardOf(&view);
    try std.testing.expectEqual(first, try scratch.boardOf(&view));
    try std.testing.expectEqual(first, scratch.board(&view));
}

test "a changed slice, another view or forget builds the Board anew" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: Scratch = .{ .arena = arena.allocator() };
    var view = testView(&.{testUnit(1)});
    const first = try scratch.boardOf(&view);
    view.units = &.{ testUnit(1), testUnit(2) };
    const second = try scratch.boardOf(&view);
    try std.testing.expect(first != second);
    try std.testing.expectEqual(1, first.bodies.len);
    try std.testing.expectEqual(2, second.bodies.len);
    const other = view;
    try std.testing.expect(second != try scratch.boardOf(&other));
    const third = try scratch.boardOf(&other);
    scratch.forget();
    try std.testing.expect(third != try scratch.boardOf(&other));
}

test "a view that does not load is refused and not cached" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: Scratch = .{ .arena = arena.allocator() };
    const view = testView(&.{ testUnit(1), testUnit(1) });
    try std.testing.expectError(error.DuplicateUnit, scratch.boardOf(&view));
    try std.testing.expect(scratch.built == null);
    try scratch.check();
}

test "running out of memory answers with an empty Board and fails the check" {
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var scratch: Scratch = .{ .arena = failing.allocator() };
    const view = testView(&.{testUnit(1)});
    const empty = scratch.board(&view);
    try std.testing.expectEqual(0, empty.bodies.len);
    try std.testing.expectError(error.OutOfMemory, scratch.check());
    try std.testing.expect(scratch.built == null);
}
