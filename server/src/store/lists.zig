//! The `lists` table. Owned by task S4.

const std = @import("std");
const api = @import("api");
const Store = @import("Store.zig");

/// The list if `user_id` owns it. Always null until S4.
pub fn findOwned(
    store: *Store,
    arena: std.mem.Allocator,
    user_id: api.UserId,
    list_id: api.ListId,
) !?api.ArmyList {
    _ = .{ store, arena, user_id, list_id };
    return null;
}
