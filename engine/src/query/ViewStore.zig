//! Views the browser sent once and now names by handle (`wasm_abi.setViewJson`), so a query
//! does not send and parse the whole view again. Each view lives in its own arena until dropped.
//! Nothing writes to a held view: a query reads a shallow copy, and `apply` replaces the slices
//! it changes instead of writing into them.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const GameView = @import("../game_view.zig").GameView;

const ViewStore = @This();

/// Soft limit, views: how many are held at once. The browser holds at most this many
/// (`engine.ts`) and drops the least recently used; a store that is full refuses another.
pub const views_max = 8;

/// Names a held view. 0 names none.
pub const Handle = u32;

pub const PutError = Allocator.Error || error{ TooManyViews, UnreadableView };

slots: [views_max]?Slot = @splat(null),
handle_last: Handle = 0,

const Slot = struct {
    handle: Handle,
    arena: std.heap.ArenaAllocator,
    view: GameView,
};

/// Parses `json` into a new arena and holds the view. Nothing in it points into `json`.
pub fn put(store: *ViewStore, gpa: Allocator, json: []const u8) PutError!Handle {
    const slot = for (&store.slots) |*slot| {
        if (slot.* == null) break slot;
    } else return error.TooManyViews;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const options: std.json.ParseOptions = .{ .allocate = .alloc_always };
    const parsed = std.json.parseFromSliceLeaky(GameView, arena.allocator(), json, options);
    const view = parsed catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnreadableView,
    };
    // Wraps after 2^32 views; 0 stays unused.
    store.handle_last +%= 1;
    if (store.handle_last == 0) store.handle_last = 1;
    assert(store.get(store.handle_last) == null);
    slot.* = .{ .handle = store.handle_last, .arena = arena, .view = view };
    return store.handle_last;
}

/// The held view, or null when `handle` names none (never held, or dropped).
pub fn get(store: *const ViewStore, handle: Handle) ?*const GameView {
    if (handle == 0) return null;
    for (&store.slots) |*slot| {
        if (slot.*) |*held| {
            if (held.handle == handle) return &held.view;
        }
    }
    return null;
}

/// Frees the view. A handle that names none is ignored.
pub fn drop(store: *ViewStore, handle: Handle) void {
    if (handle == 0) return;
    for (&store.slots) |*slot| {
        const held = slot.* orelse continue;
        if (held.handle != handle) continue;
        held.arena.deinit();
        slot.* = null;
        return;
    }
}

const test_view_json =
    \\{"rules_version":"v2026_12","round":2,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[]},"units":[],"decisions":[]}
;

test "a held view is read by its handle until dropped, then the slot is free again" {
    const gpa = std.testing.allocator;
    var store: ViewStore = .{};
    var handles: [views_max]Handle = undefined;
    for (&handles) |*handle| handle.* = try store.put(gpa, test_view_json);
    try std.testing.expectError(error.TooManyViews, store.put(gpa, test_view_json));
    try std.testing.expectEqual(2, store.get(handles[3]).?.round);
    store.drop(handles[3]);
    try std.testing.expectEqual(null, store.get(handles[3]));
    store.drop(handles[3]);
    const again = try store.put(gpa, test_view_json);
    try std.testing.expect(again != handles[3]);
    try std.testing.expectEqual(null, store.get(0));
    for (handles) |handle| store.drop(handle);
    store.drop(again);
}

test "an unreadable view is refused and holds nothing" {
    const gpa = std.testing.allocator;
    var store: ViewStore = .{};
    try std.testing.expectError(error.UnreadableView, store.put(gpa, "{\"round\":"));
    for (store.slots) |slot| try std.testing.expectEqual(null, slot);
}
