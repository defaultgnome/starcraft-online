//! A user's own army lists, for handlers: every read and write is by owner, so another user's
//! list is as good as missing, and every list is costed the same way.

const api = @import("api");
const Store = @import("../store/Store.zig");
const lists = @import("../store/lists.zig");
const rules = @import("validate.zig");
const Allocator = @import("std").mem.Allocator;

pub const count_max = lists.lists_per_user_max;
pub const fingerprint = lists.fingerprint;
pub const summary = lists.summary;

pub fn all(store: *Store, arena: Allocator, owner: api.UserId) ![]const api.ArmyList {
    return lists.allOwned(store, arena, owner, rules.minerals);
}

pub fn find(store: *Store, arena: Allocator, owner: api.UserId, id: api.ListId) !?api.ArmyList {
    return lists.findOwned(store, arena, owner, id, rules.minerals);
}

/// `error.TooManyLists` at `count_max`.
pub fn insert(
    store: *Store,
    arena: Allocator,
    owner: api.UserId,
    input: api.ListInput,
    now_s: u32,
) !api.ArmyList {
    return lists.insert(store, arena, owner, input, now_s, rules.minerals);
}

/// Null when the owner has no such list.
pub fn update(
    store: *Store,
    arena: Allocator,
    owner: api.UserId,
    id: api.ListId,
    input: api.ListInput,
    now_s: u32,
) !?api.ArmyList {
    return lists.update(store, arena, owner, id, input, now_s, rules.minerals);
}

/// False when the owner has no such list.
pub fn delete(store: *Store, owner: api.UserId, id: api.ListId) !bool {
    return lists.delete(store, owner, id);
}
