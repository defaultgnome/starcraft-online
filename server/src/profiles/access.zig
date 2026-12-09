//! What handlers may read about a player: the one door to the profile and history stores.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");
const history = @import("../store/history.zig");
const users = @import("../store/users.zig");
const Allocator = std.mem.Allocator;

pub const page_len_max = history.page_len_max;
pub const profile = history.profile;
pub const page = history.page;
pub const leaderboard = history.leaderboard;
/// A player as the table shows them.
pub const publicUser = users.publicUser;

pub fn exists(store: *Store, arena: Allocator, id: api.UserId) !bool {
    return try users.findById(store, arena, id) != null;
}
