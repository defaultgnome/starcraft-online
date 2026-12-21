//! The `lists` table. The payload is the `ListInput` as JSON; minerals are recomputed on read.
//! The `scale` column is write-only: the scale's name, or "custom". Payloads stored before Custom
//! hold `scale` where `limits` now is.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const users = @import("users.zig");
const Store = @import("Store.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.lists);

/// Soft limit, per user.
pub const lists_per_user_max = 50;

/// The `scale` column of a list with Custom limits.
const custom_column = "custom";

/// Costs a list's units. The caller passes it in: costs come from the content, not the database.
pub const Minerals = *const fn ([]const api.ListUnit) u32;

const select_row = "SELECT id, payload_json, updated_at, name, faction, scale FROM lists";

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
    while (try statement.step()) {
        const list = readRow(statement, arena, minerals) catch |err| {
            if (err != error.Corrupt) return err;
            log.warn("a stored list is unreadable and left out", .{});
            continue;
        };
        try found.append(arena, list);
    }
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
    return readRow(statement, arena, minerals) catch |err| switch (err) {
        error.Corrupt => null,
        else => err,
    };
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
        .limits = list.limits,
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
    const column = scaleColumn(input.limits);
    try statement.bind(.{ user_id, input.name, input.faction, column, payload, now_s });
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
    const column = scaleColumn(input.limits);
    try statement.bind(.{ user_id, list_id, input.name, input.faction, column, payload, now_s });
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
    const id = try statement.columnInt(api.ListId, 0);
    const updated_at_s = try statement.columnInt(u32, 2);
    const payload = try statement.columnText(arena, 1);
    const stored = std.json.parseFromSliceLeaky(Stored, arena, payload, .{
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        // Content changed under the list (a removed unit, say): it is kept and shown, empty.
        else => return unplayable(statement, arena, id, updated_at_s),
    };
    // Neither `limits` nor `scale`: no limits to check it against.
    const limits = stored.limits orelse if (stored.scale) |scale|
        api.Limits{ .scale = scale }
    else
        return unplayable(statement, arena, id, updated_at_s);
    return armyList(id, stored.input(limits), updated_at_s, minerals);
}

/// The payload as stored: also lists from before Custom (a `scale`) and before Draft cards.
const Stored = struct {
    name: []const u8,
    faction: api.Faction,
    limits: ?api.Limits = null,
    scale: ?api.EngagementScale = null,
    units: []const api.ListUnit,
    faction_card: ?api.FactionCardId = null,
    tactical_cards: []const api.TacticalCardId = &.{},
    creep_card: ?api.CreepCardId = null,
    virus_card: ?api.VirusCardId = null,
    mission_cards: []const api.MissionCardId = &.{},
    deployment_cards: []const api.DeploymentCardId = &.{},

    fn input(stored: Stored, limits: api.Limits) api.ListInput {
        return .{
            .name = stored.name,
            .faction = stored.faction,
            .limits = limits,
            .units = stored.units,
            .faction_card = stored.faction_card,
            .tactical_cards = stored.tactical_cards,
            .creep_card = stored.creep_card,
            .virus_card = stored.virus_card,
            .mission_cards = stored.mission_cards,
            .deployment_cards = stored.deployment_cards,
        };
    }
};

fn scaleColumn(limits: api.Limits) []const u8 {
    return switch (limits) {
        .scale => |scale| @tagName(scale),
        .custom => custom_column,
    };
}

/// The list as far as its own columns tell; its units and cards are dropped.
fn unplayable(
    statement: sqlite.Statement,
    arena: Allocator,
    id: api.ListId,
    updated_at_s: u32,
) !api.ArmyList {
    log.warn("list {d} no longer parses under the current content", .{id});
    const faction_text = try statement.columnText(arena, 4);
    return .{
        .id = id,
        .name = try statement.columnText(arena, 3),
        .faction = std.meta.stringToEnum(api.Faction, faction_text) orelse return error.Corrupt,
        .limits = try columnLimits(statement, arena),
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
        .virus_card = null,
        .mission_cards = &.{},
        .deployment_cards = &.{},
        .minerals = 0,
        .playable = false,
        .updated_at_s = updated_at_s,
    };
}

/// The limits the row's own columns tell. Custom limits are read from the payload when it still
/// parses; otherwise zero (the list is not playable anyway).
fn columnLimits(statement: sqlite.Statement, arena: Allocator) !api.Limits {
    const text = try statement.columnText(arena, 5);
    if (std.meta.stringToEnum(api.EngagementScale, text)) |scale| return .{ .scale = scale };
    if (!std.mem.eql(u8, text, custom_column)) return error.Corrupt;
    const Own = struct { limits: ?api.Limits = null };
    const payload = try statement.columnText(arena, 1);
    const own = std.json.parseFromSliceLeaky(Own, arena, payload, .{
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => Own{},
    };
    if (own.limits == null) log.warn("a Custom list's limits are unreadable: shown as 0/0", .{});
    return own.limits orelse .{ .custom = .{ .minerals_max = 0, .gas_max = 0 } };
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
        .limits = input.limits,
        .units = input.units,
        .faction_card = input.faction_card,
        .tactical_cards = input.tactical_cards,
        .creep_card = input.creep_card,
        .virus_card = input.virus_card,
        .mission_cards = input.mission_cards,
        .deployment_cards = input.deployment_cards,
        .minerals = minerals(input.units),
        .playable = true,
        .updated_at_s = updated_at_s,
    };
}

fn flat(units: []const api.ListUnit) u32 {
    return @intCast(100 * units.len);
}

const sample: api.ListInput = .{
    .name = "Raiders",
    .faction = .terran,
    .limits = .{ .scale = .skirmish },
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

test "a stored list with an unknown tag is still listed, as not playable" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    const good = try insert(&store, arena, mira, sample, 1, flat);
    try store.db.exec(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (1, 'Old', 'terran', 'skirmish',
        \\  '{"name":"Old","faction":"terran","scale":"skirmish",
        \\  "units":[{"profile":"removed_unit","models":2}]}', 0, 5)
    );

    const all = try allOwned(&store, arena, mira, flat);
    try std.testing.expectEqual(@as(usize, 2), all.len);
    try std.testing.expectEqualStrings("Old", all[0].name);
    try std.testing.expect(!all[0].playable);
    try std.testing.expectEqual(@as(usize, 0), all[0].units.len);
    try std.testing.expectEqual(good.id, all[1].id);
    try std.testing.expect(all[1].playable);
    const found = (try findOwned(&store, arena, mira, all[0].id, flat)).?;
    try std.testing.expect(!found.playable);
}

test "a list with a removed faction does not fail the listing" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    const good = try insert(&store, arena, mira, sample, 1, flat);
    try store.db.exec(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (1, 'Gone', 'removed', 'skirmish', '{"faction":"removed"}', 0, 5)
    );
    const all = try allOwned(&store, arena, mira, flat);
    try std.testing.expectEqual(@as(usize, 1), all.len);
    try std.testing.expectEqual(good.id, all[0].id);
    try std.testing.expectEqual(null, try findOwned(&store, arena, mira, good.id + 1, flat));
}

test "saving an unplayable list again makes it playable" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    try store.db.exec(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (1, 'Old', 'terran', 'skirmish', '{"units":[{"profile":"removed"}]}', 0, 5)
    );
    const fixed = (try update(&store, arena, mira, 1, sample, 6, flat)).?;
    try std.testing.expect(fixed.playable);
    const again = (try findOwned(&store, arena, mira, 1, flat)).?;
    try std.testing.expect(again.playable);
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
    // Same limits and Minerals, same second: only the name differs.
    var renamed = sample;
    renamed.name = "Sneaky";
    _ = try update(&store, arena, mira, made.id, renamed, 1, flat);
    const after = try fingerprint(arena, (try findOwned(&store, arena, mira, made.id, flat)).?);
    try std.testing.expect(frozen != after);
}

test "Custom limits and Draft cards are stored and read back" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    var custom = sample;
    custom.limits = .{ .custom = .{ .minerals_max = 1500, .gas_max = 7 } };
    custom.mission_cards = &.{ .supply_drop, .frontlines_skirmish };
    custom.deployment_cards = &.{ .typhoon, .frontier };
    const made = try insert(&store, arena, mira, custom, 1, flat);
    const read = (try findOwned(&store, arena, mira, made.id, flat)).?;
    try std.testing.expectEqualDeep(custom.limits, read.limits);
    try std.testing.expectEqualDeep(custom.mission_cards, read.mission_cards);
    try std.testing.expectEqualDeep(custom.deployment_cards, read.deployment_cards);
    const statement = try store.db.prepare("SELECT scale FROM lists WHERE id = ?1");
    defer statement.deinit();
    try statement.bind(.{made.id});
    try std.testing.expect(try statement.step());
    try std.testing.expectEqualStrings("custom", try statement.columnText(arena, 0));
}

test "a list stored before Custom and Draft cards reads as a scale list without cards" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try users.insert(&store, .{ .username = "Mira" }, 0);
    try store.db.exec(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (1, 'Old', 'terran', 'standard',
        \\  '{"name":"Old","faction":"terran","scale":"standard",
        \\  "units":[{"profile":"marine","models":6,"upgrades":[]}]}', 0, 5)
    );
    const all = try allOwned(&store, arena, mira, flat);
    try std.testing.expectEqual(@as(usize, 1), all.len);
    try std.testing.expect(all[0].playable);
    try std.testing.expectEqualDeep(api.Limits{ .scale = .standard }, all[0].limits);
    try std.testing.expectEqual(@as(usize, 0), all[0].mission_cards.len);
    try std.testing.expectEqual(@as(usize, 0), all[0].deployment_cards.len);
    try std.testing.expectEqual(@as(usize, 1), all[0].units.len);
}
