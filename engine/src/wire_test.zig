//! Every Command, Event and Decision variant survives std.json.

const std = @import("std");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;

test "every Command round-trips through std.json" {
    try roundTrips(Command);
}

test "every Event round-trips through std.json" {
    try roundTrips(Event);
}

test "every Decision round-trips through std.json" {
    try roundTrips(Decision);
}

fn roundTrips(comptime Union: type) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const info = @typeInfo(Union).@"union";
    inline for (info.field_names, info.field_types) |name, Payload| {
        const value = @unionInit(Union, name, comptime sample(Payload));
        const sent = try std.json.Stringify.valueAlloc(arena.allocator(), value, .{});
        const parsed = try std.json.parseFromSliceLeaky(Union, arena.allocator(), sent, .{});
        const again = try std.json.Stringify.valueAlloc(arena.allocator(), parsed, .{});
        try std.testing.expectEqualStrings(sent, again);
    }
}

/// A value of `T` with nothing left empty, so every nested field crosses the wire.
fn sample(comptime T: type) T {
    @setEvalBranchQuota(20_000);
    switch (@typeInfo(T)) {
        .void => return {},
        .bool => return true,
        .int => return 1,
        .@"enum" => |info| return @field(T, info.field_names[info.field_names.len - 1]),
        .optional => |info| return sample(info.child),
        .pointer => |info| {
            if (info.child == u8) return "x";
            const items = [_]info.child{sample(info.child)};
            return &items;
        },
        .array => |info| return @splat(sample(info.child)),
        .@"union" => |info| return @unionInit(
            T,
            info.field_names[0],
            sample(info.field_types[0]),
        ),
        .@"struct" => |info| {
            var value: T = undefined;
            for (info.field_names, info.field_types) |name, Field| {
                @field(value, name) = sample(Field);
            }
            return value;
        },
        else => @compileError(@typeName(T) ++ ": no sample"),
    }
}
