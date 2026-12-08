//! The `lists` table. The payload is the `ListInput` as JSON; minerals are recomputed on read.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const users = @import("users.zig");
const Store = @import("Store.zig");
const Allocator = std.mem.Allocator;

/// Soft limit, per user.
pub const lists_per_user_max = 50;

/// Costs a list's units. The caller passes it in: costs come from the content, not the database.
pub const Minerals = *const fn ([]const api.ListUnit) u32;

const select_row = "SELECT id, payload_json, updated_at FROM lists";

/// The user's lists, newest first.
pub fn allOwned(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    minerals: Minerals,
) ![]const api.ArmyList {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        select_row ++ " WHERE user_id = ?1 ORDER BY updated_at DESC, id DESC LIMIT ?2",
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, lists_per_user_max });
    var found: std.ArrayList(api.ArmyList) = .empty;
    while (try statement.step()) try found.append(arena, try readRow(statement, arena, minerals));
    return found.items;
}

/// The list if `user_id` owns it.
pub fn findOwned(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    list_id: api.ListId,
    minerals: Minerals,
) !?api.ArmyList {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(select_row ++ " WHERE user_id = ?1 AND id = ?2");
    defer statement.deinit();
    try statement.bind(.{ user_id, list_id });
    if (!try statement.step()) return null;
    return try readRow(statement, arena, minerals);
}

/// Identifies the list's content and edit time: it differs after any edit.
pub fn fingerprint(arena: Allocator, list: api.ArmyList) !u64 {
    const json = try std.json.Stringify.valueAlloc(arena, list, .{});
    return std.hash.Wyhash.hash(0, json);
}

pub fn summary(list: api.ArmyList) api.ListSummary {
    return .{
        .id = list.id,
        .name = list.name,
        .faction = list.faction,
        .scale = list.scale,
        .minerals = list.minerals,
    };
}

/// `error.TooManyLists` at `lists_per_user_max`. The input is already checked.
pub fn insert(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    input: api.ListInput,
    now_s: u32,
    minerals: Minerals,
) !api.ArmyList {
    const payload = try std.json.Stringify.valueAlloc(arena, input, .{});
    store.lock();
    defer store.unlock();
    if (try countOwned(store, user_id) >= lists_per_user_max) return error.TooManyLists;
    const statement = try store.db.prepare(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6)
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, input.name, input.faction, input.scale, payload, now_s });
    // An INSERT returns no row.
    _ = try statement.step();
    const id = std.math.cast(api.ListId, store.db.lastInsertId()) orelse return error.Corrupt;
    return armyList(id, input, now_s, minerals);
}

/// Null when `user_id` owns no such list.
pub fn update(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    list_id: api.ListId,
    input: api.ListInput,
    now_s: u32,
    minerals: Minerals,
) !?api.ArmyList {
    const payload = try std.json.Stringify.valueAlloc(arena, input, .{});
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\UPDATE lists SET name = ?3, faction = ?4, scale = ?5, payload_json = ?6, updated_at = ?7
        \\WHERE user_id = ?1 AND id = ?2
    );
    defer statement.deinit();
    try statement.bind(.{
        user_id,     list_id, input.name, input.faction,
        input.scale, payload, now_s,
    });
    // An UPDATE returns no row.
    _ = try statement.step();
    if (store.db.changes() == 0) return null;
    return armyList(list_id, input, now_s, minerals);
}

/// False when `user_id` owns no such list.
pub fn delete(store: *Store, user_id: api.UserId, list_id: api.ListId) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare("DELETE FROM lists WHERE user_id = ?1 AND id = ?2");
    defer statement.deinit();
    try statement.bind(.{ user_id, list_id });
    // A DELETE returns no row.
    _ = try statement.step();
    return store.db.changes() > 0;
}

/// The caller holds the lock.
fn countOwned(store: *Store, user_id: api.UserId) sqlite.Error!u32 {
    const statement = try store.db.prepare("SELECT count(*) FROM lists WHERE user_id = ?1");
    defer statement.deinit();
    try statement.bind(.{user_id});
    if (!try statement.step()) return error.Sqlite;
    return statement.columnInt(u32, 0);
}

fn readRow(statement: sqlite.Statement, arena: Allocator, minerals: Minerals) !api.ArmyList {
    const payload = try statement.columnText(arena, 1);
    const input = try std.json.parseFromSliceLeaky(api.ListInput, arena, payload, .{
        .ignore_unknown_fields = true,
    });
    return armyList(
        try statement.columnInt(api.ListId, 0),
        input,
        try statement.columnInt(u32, 2),
        minerals,
    );
}

fn armyList(
    id: api.ListId,
    input: api.ListInput,
    updated_at_s: u32,
    minerals: Minerals,
) api.ArmyList {
    return .{
        .id = id,
        .name = input.name,
        .faction = input.faction,
        .scale = input.scale,
        .units = input.units,
        .faction_card = input.faction_card,
        .tactical_cards = input.tactical_cards,
        .creep_card = input.creep_card,
        .minerals = minerals(input.units),
        .updated_at_s = updated_at_s,
    };
}

fn flat(units: []const api.ListUnit) u32 {
    return @intCast(100 * units.len);
}

const sample: api.ListInput = .{
    .name = "Raiders",
    .faction = .terran,
    .scale = .skirmish,
    .units = &.{.{ .profile = .marine, .models = 6 }},
};

test "a list is created, read, updated and deleted by its owner only" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    const vex = try users.insert(&store, .{ .username = "Vex" }, 0);

    const first = try insert(&store, arena, mira, sample, 1, flat);
    const second = try insert(&store, arena, mira, sample, 2, flat);
    var renamed = sample;
    renamed.name = "Wall";
    try std.testing.expectEqual(null, try update(&store, arena, vex, first.id, renamed, 3, flat));
    try std.testing.expect((try update(&store, arena, mira, first.id, renamed, 3, flat)) != null);

    const all = try allOwned(&store, arena, mira, flat);
    try std.testing.expectEqual(@as(usize, 2), all.len);
    try std.testing.expectEqual(first.id, all[0].id);
    try std.testing.expectEqualStrings("Wall", all[0].name);
    try std.testing.expectEqual(second.id, all[1].id);
    try std.testing.expectEqual(flat(sample.units), all[1].minerals);
    try std.testing.expectEqual(@as(usize, 0), (try allOwned(&store, arena, vex, flat)).len);

    try std.testing.expectEqual(null, try findOwned(&store, arena, vex, first.id, flat));
    try std.testing.expect(!try delete(&store, vex, first.id));
    try std.testing.expect(try delete(&store, mira, first.id));
    try std.testing.expectEqual(null, try findOwned(&store, arena, mira, first.id, flat));
}

test "the list after the last allowed one is refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    for (0..lists_per_user_max) |_| {
        const list = try insert(&store, arena, mira, sample, 0, flat);
        try std.testing.expect(list.id > 0);
    }
    try std.testing.expectError(error.TooManyLists, insert(&store, arena, mira, sample, 0, flat));
}

test "any edit changes the fingerprint, an unchanged list does not" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    const made = try insert(&store, arena, mira, sample, 1, flat);
    const frozen = try fingerprint(arena, (try findOwned(&store, arena, mira, made.id, flat)).?);
    const same = try fingerprint(arena, (try findOwned(&store, arena, mira, made.id, flat)).?);
    try std.testing.expectEqual(frozen, same);
    // Same scale and Minerals, same second: only the name differs.
    var renamed = sample;
    renamed.name = "Sneaky";
    _ = try update(&store, arena, mira, made.id, renamed, 1, flat);
    const after = try fingerprint(arena, (try findOwned(&store, arena, mira, made.id, flat)).?);
    try std.testing.expect(frozen != after);
}
