//! Every Command, Event and Decision variant survives std.json.

const std = @import("std");
const command = @import("command.zig");
const Command = command.Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Trigger = @import("trigger.zig").Trigger;

test "every Command round-trips through std.json" {
    try roundTrips(Command);
}

test "every Event round-trips through std.json" {
    try roundTrips(Event);
}

test "every Decision round-trips through std.json" {
    try roundTrips(Decision);
}

// A sample of a union is its first variant only, so these nested ones are walked themselves.
test "every Target, deploy variant, Discount and Trigger round-trips through std.json" {
    try roundTrips(command.Target);
    try roundTrips(command.DeployVia);
    try roundTrips(command.Discount);
    try roundTrips(Trigger);
}

test "commands recorded before the new fields still parse" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const old = [_][]const u8{
        \\{"use_ability":{"unit":1,"owner":{"unit":1},"ability":"stimpack","targets":[],
        \\"payment":[]}}
        ,
        \\{"deploy":{"unit":1,"to":{"x":1,"y":1}}}
        ,
        \\{"move":{"unit":1,"to":{"x":1,"y":1}}}
        ,
        \\{"declare_charge":{"unit":1,"targets":[2]}}
        ,
        \\{"charge_move":{"to":{"x":1,"y":1}}}
        ,
        \\{"react":{"unit":1,"ability":"stimpack","targets":[],"payment":[]}}
        ,
    };
    var parsed: [old.len]Command = undefined;
    for (old, &parsed) |sent, *into| {
        into.* = try std.json.parseFromSliceLeaky(Command, arena.allocator(), sent, .{});
    }
    try std.testing.expectEqual(0, parsed[0].use_ability.option);
    try std.testing.expectEqual(null, parsed[0].use_ability.path);
    try std.testing.expectEqual(0, parsed[0].use_ability.discounts.len);
    try std.testing.expect(parsed[1].deploy.via == .entry_edge);
    try std.testing.expectEqual(null, parsed[2].move.facing);
    try std.testing.expectEqual(0, parsed[2].move.follower_facings.len);
    try std.testing.expectEqual(0, parsed[3].declare_charge.nominated.len);
    try std.testing.expectEqual(null, parsed[4].charge_move.facing);
    try std.testing.expectEqual(0, parsed[4].charge_move.follower_facings.len);
    try std.testing.expectEqual(0, parsed[4].charge_move.impact.len);
    try std.testing.expectEqual(0, parsed[5].react.discounts.len);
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
