//! Input checks and list legality.

const std = @import("std");
const api = @import("api");
const data = @import("data");

/// Soft limit, bytes.
pub const name_len_max = 40;
/// Soft limit.
pub const units_max = 30;

const name_message = std.fmt.comptimePrint(
    "Name the list with 1 to {d} characters.",
    .{name_len_max},
);
const units_message = std.fmt.comptimePrint("A list holds 1 to {d} units.", .{units_max});

/// Why an input is refused: the message and request field of a `Failure`.
pub const Problem = struct { message: []const u8, field: []const u8 };

/// Null when the input may be stored.
pub fn check(input_list: api.ListInput) ?Problem {
    if (input_list.name.len == 0 or input_list.name.len > name_len_max) {
        return .{ .message = name_message, .field = "name" };
    }
    if (input_list.units.len == 0 or input_list.units.len > units_max) {
        return .{ .message = units_message, .field = "units" };
    }
    for (input_list.units) |unit| {
        const card = data.units[@backingInt(unit.profile)];
        if (card.faction != input_list.faction) {
            return .{ .message = "Every unit must be of the list's faction.", .field = "units" };
        }
        if (unit.models < card.models_min or unit.models > card.models_max) {
            return .{ .message = "A unit has too few or too many models.", .field = "units" };
        }
    }
    return null;
}

pub fn minerals(units: []const api.ListUnit) u32 {
    var sum: u32 = 0;
    for (units) |unit| sum += data.units[@backingInt(unit.profile)].cost_minerals;
    return sum;
}

pub fn legality(_: api.ArmyList) api.ListValidation {
    // ponytail: accepts everything until engine/src/lists.zig exists.
    return .{ .legal = true, .problems = &.{} };
}

const Case = struct { input: api.ListInput, field: ?[]const u8 };

test "inputs are refused by field" {
    const min = data.units[0].models_min;
    const max = data.units[0].models_max;
    const long: [name_len_max + 1]u8 = @splat('a');
    const one = [_]api.ListUnit{.{ .profile = .marine, .models = min }};
    const few = [_]api.ListUnit{.{ .profile = .marine, .models = min - 1 }};
    const many = [_]api.ListUnit{.{ .profile = .marine, .models = max + 1 }};
    const full: [units_max]api.ListUnit = @splat(one[0]);
    const over: [units_max + 1]api.ListUnit = @splat(one[0]);
    const cases = [_]Case{
        .{ .input = input("A", .terran, &one), .field = null },
        .{ .input = input(long[0..name_len_max], .terran, &full), .field = null },
        .{ .input = input("", .terran, &one), .field = "name" },
        .{ .input = input(&long, .terran, &one), .field = "name" },
        .{ .input = input("A", .terran, &.{}), .field = "units" },
        .{ .input = input("A", .terran, &over), .field = "units" },
        .{ .input = input("A", .terran, &few), .field = "units" },
        .{ .input = input("A", .terran, &many), .field = "units" },
        .{ .input = input("A", .zerg, &one), .field = "units" },
    };
    for (cases) |case| {
        const problem = check(case.input);
        if (case.field) |field| {
            try std.testing.expectEqualStrings(field, problem.?.field);
        } else try std.testing.expectEqual(null, problem);
    }
}

fn input(name: []const u8, faction: api.Faction, units: []const api.ListUnit) api.ListInput {
    return .{ .name = name, .faction = faction, .scale = .skirmish, .units = units };
}

test "minerals is the sum of the units' costs" {
    const units = [_]api.ListUnit{
        .{ .profile = .marine, .models = 6 },
        .{ .profile = .marauder, .models = 2 },
    };
    const expected = @as(u32, data.units[0].cost_minerals) + data.units[1].cost_minerals;
    try std.testing.expectEqual(expected, minerals(&units));
}
