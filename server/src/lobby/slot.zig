//! One table as the lobby keeps it, the copies it hands out, and who a change concerns.

const std = @import("std");
const api = @import("api");
const invite = @import("invite.zig");
const Allocator = std.mem.Allocator;

pub const name_bytes_max = api.table_name_bytes_max;
/// Soft limit, bytes: wider than the limits on usernames and list names, which their owners
/// enforce.
const label_len_max = 64;

pub const Name = Text(name_bytes_max);
const Label = Text(label_len_max);

/// What happened to one table, and who knew it before.
pub const Change = struct {
    table_id: api.TableId,
    /// With the invite code; null when the table is gone.
    table: ?api.Table,
    seated_before: [2]?api.UserId,
    public_before: bool,

    pub const Audience = enum { seated, public, removed, nothing };

    /// What `user_id` is told: private tables are known only to their seated players.
    pub fn audienceOf(change: Change, user_id: api.UserId) Audience {
        if (change.table) |table| {
            for (table.seats) |maybe| {
                const seat = maybe orelse continue;
                if (seat.user.id == user_id) return .seated;
            }
            if (!table.settings.private) return .public;
        }
        if (change.public_before) return .removed;
        for (change.seated_before) |seated| {
            if (seated == user_id) return .removed;
        }
        return .nothing;
    }
};

/// Who knew a table, noted before changing it.
const Before = struct {
    table_id: api.TableId,
    seated: [2]?api.UserId,
    public: bool,

    pub fn removed(before: Before) Change {
        return .{
            .table_id = before.table_id,
            .table = null,
            .seated_before = before.seated,
            .public_before = before.public,
        };
    }

    pub fn after(before: Before, arena: Allocator, table: *const Slot) !Change {
        var change = before.removed();
        change.table = try table.view(arena, table.hostId());
        return change;
    }
};

pub const Slot = struct {
    id: api.TableId,
    name: Name,
    settings: api.TableSettings,
    invite_code: invite.Code,
    created_at_s: u32,
    /// Seat 0 is the host and is never empty.
    seats: [2]?Seat,
    started: bool = false,
    /// Set for a table opened from a saved game: no seat chooses a list.
    resumed: ?api.TableResume = null,

    pub fn hostId(table: *const Slot) api.UserId {
        return table.seats[0].?.user.id;
    }

    pub fn seatOf(table: *const Slot, user_id: api.UserId) ?usize {
        for (table.seats, 0..) |maybe, index| {
            const seat = maybe orelse continue;
            if (seat.user.id == user_id) return index;
        }
        return null;
    }

    pub fn visibleTo(table: *const Slot, user_id: api.UserId) bool {
        return !table.settings.private or table.seatOf(user_id) != null;
    }

    pub fn anyReady(table: *const Slot) bool {
        for (table.seats) |maybe| {
            const seat = maybe orelse continue;
            if (seat.ready) return true;
        }
        return false;
    }

    pub fn status(table: *const Slot) api.TableStatus {
        if (table.started) return .started;
        for (table.seats) |maybe| {
            const seat = maybe orelse return .waiting;
            if (!seat.ready) return .waiting;
        }
        return .ready;
    }

    /// The invite code is included only for a seated `viewer`.
    pub fn view(table: *const Slot, arena: Allocator, viewer: api.UserId) !api.Table {
        var seats: [2]?api.Seat = .{ null, null };
        for (&seats, &table.seats) |*out, *maybe| {
            if (maybe.*) |*seat| out.* = try seat.view(arena);
        }
        const seated = table.seatOf(viewer) != null;
        return .{
            .id = table.id,
            .name = try table.name.copy(arena),
            .host_id = table.hostId(),
            .seats = seats,
            .settings = table.settings,
            .status = table.status(),
            .invite_code = if (seated) try arena.dupe(u8, &table.invite_code) else null,
            .created_at_s = table.created_at_s,
            .resumed = table.resumed,
        };
    }

    pub fn before(table: *const Slot) Before {
        var seated: [2]?api.UserId = .{ null, null };
        for (&seated, table.seats) |*out, seat| {
            if (seat) |present| out.* = present.user.id;
        }
        return .{ .table_id = table.id, .seated = seated, .public = !table.settings.private };
    }
};

pub const Seat = struct {
    user: User,
    list: ?List = null,
    ready: bool = false,
    away_since_s: ?u32 = null,

    fn view(seat: *const Seat, arena: Allocator) !api.Seat {
        return .{
            .user = .{
                .id = seat.user.id,
                .username = try seat.user.username.copy(arena),
                .icon_id = seat.user.icon_id,
                .deleted = false,
                .guest = seat.user.guest,
            },
            .list = if (seat.list) |*list| try list.view(arena) else null,
            .ready = seat.ready,
        };
    }
};

const User = struct {
    id: api.UserId,
    username: Label,
    icon_id: u16,
    guest: bool,

    pub fn init(user: api.PublicUser) !User {
        return .{
            .id = user.id,
            .username = try .init(user.username),
            .icon_id = user.icon_id,
            .guest = user.guest,
        };
    }
};

pub const List = struct {
    id: api.ListId,
    name: Label,
    faction: api.Faction,
    limits: api.Limits,
    minerals: u32,
    /// Of the list's content when it was chosen or last changed; see `lists.fingerprint`.
    fingerprint: u64,

    pub fn init(summary: api.ListSummary, fingerprint: u64) !List {
        return .{
            .fingerprint = fingerprint,
            .id = summary.id,
            .name = try .init(summary.name),
            .faction = summary.faction,
            .limits = summary.limits,
            .minerals = summary.minerals,
        };
    }

    fn view(list: *const List, arena: Allocator) !api.ListSummary {
        return .{
            .id = list.id,
            .name = try list.name.copy(arena),
            .faction = list.faction,
            .limits = list.limits,
            .minerals = list.minerals,
        };
    }
};

/// Text a table keeps after the request that carried it is gone.
fn Text(comptime len_max: u8) type {
    return struct {
        bytes: [len_max]u8,
        len: u8,

        const Self = @This();

        pub fn init(text: []const u8) error{NameInvalid}!Self {
            if (text.len > len_max) return error.NameInvalid;
            var result: Self = .{ .bytes = @splat(0), .len = @intCast(text.len) };
            @memcpy(result.bytes[0..text.len], text);
            return result;
        }

        fn copy(text: *const Self, arena: Allocator) ![]const u8 {
            return arena.dupe(u8, text.bytes[0..text.len]);
        }
    };
}
