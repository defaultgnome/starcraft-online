//! Input checks and list legality.

const std = @import("std");
const api = @import("api");
const data = @import("data");

/// Soft limit, bytes.
pub const name_len_max = 40;
/// Soft limit.
pub const units_max = 30;
/// Soft limit.
pub const tactical_cards_max = 20;

const name_message = std.fmt.comptimePrint(
    "Name the list with 1 to {d} characters.",
    .{name_len_max},
);
const units_message = std.fmt.comptimePrint("A list holds 1 to {d} units.", .{units_max});

/// Why an input is refused: the message and request field of a `Failure`.
pub const Problem = struct { message: []const u8, field: []const u8 };

/// Null when the input may be stored: every id exists for what holds it. Whether the army obeys
/// the rules (slots, uniqueness, required Faction Card) is `legality`'s question.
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
        if (cost(unit) == null) {
            return .{
                .message = "A unit has a model count or upgrade its card lacks.",
                .field = "units",
            };
        }
    }
    return checkCards(input_list);
}

fn checkCards(list: api.ListInput) ?Problem {
    if (list.faction_card) |id| {
        if (data.faction_cards[@backingInt(id)].faction != list.faction) {
            return .{
                .message = "The Faction Card is of another faction.",
                .field = "faction_card",
            };
        }
    }
    if (list.tactical_cards.len > tactical_cards_max) {
        return .{ .message = "Too many Tactical Cards.", .field = "tactical_cards" };
    }
    for (list.tactical_cards) |id| {
        if (data.tactical_cards[@backingInt(id)].faction != list.faction) {
            return .{
                .message = "A Tactical Card is of another faction.",
                .field = "tactical_cards",
            };
        }
    }
    if (list.creep_card != null and list.faction != .zerg) {
        return .{ .message = "Only Zerg lists take a Creep Card.", .field = "creep_card" };
    }
    return null;
}

pub fn minerals(units: []const api.ListUnit) u32 {
    var sum: u32 = 0;
    for (units) |unit| sum += cost(unit) orelse 0;
    return sum;
}

/// Minerals of the card's Composition Option with the unit's model count plus its upgrades
/// (rules 9.1.6, 9.1.7). Null when the card lacks the option or an upgrade, or one repeats.
fn cost(unit: api.ListUnit) ?u32 {
    const card = data.units[@backingInt(unit.profile)];
    const option = for (card.composition, 0..) |each, index| {
        if (each.models == unit.models) break index;
    } else return null;
    var sum: u32 = card.composition[option].cost_minerals;
    for (unit.upgrades, 0..) |id, index| {
        if (std.mem.findScalar(data.UpgradeId, unit.upgrades[0..index], id) != null) return null;
        sum += for (card.upgrades) |upgrade| {
            if (upgrade.id == id) break upgrade.cost_minerals[option];
        } else return null;
    }
    return sum;
}

pub fn legality(_: api.ArmyList) api.ListValidation {
    // The seam for list legality (built separately): replace this body.
    // ponytail: accepts everything until engine/src/lists.zig exists.
    return .{ .legal = true, .problems = &.{} };
}

const Case = struct { input: api.ListInput, field: ?[]const u8 };

test "inputs are refused by field" {
    const min = data.units[0].composition[0].models;
    const long: [name_len_max + 1]u8 = @splat('a');
    const one = [_]api.ListUnit{.{ .profile = .marine, .models = min }};
    const few = [_]api.ListUnit{.{ .profile = .marine, .models = min - 1 }};
    const between = [_]api.ListUnit{.{ .profile = .marine, .models = min + 1 }};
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
        .{ .input = input("A", .terran, &between), .field = "units" },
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

test "upgrades and cards must exist for what holds them" {
    const marine = data.units[@backingInt(data.UnitProfileId.marine)];
    const models = marine.composition[0].models;
    const own = marine.upgrades[0].id;
    const upgraded = [_]api.ListUnit{
        .{ .profile = .marine, .models = models, .upgrades = &.{own} },
    };
    var list = input("A", .terran, &upgraded);
    list.faction_card = .raynors_raiders;
    list.tactical_cards = &.{ .barracks, .barracks };
    try std.testing.expectEqual(null, check(list));
    try std.testing.expectEqual(
        @as(u32, marine.composition[0].cost_minerals) + marine.upgrades[0].cost_minerals[0],
        minerals(&upgraded),
    );

    const foreign = [_]api.ListUnit{
        .{ .profile = .marine, .models = models, .upgrades = &.{.adrenal_glands} },
    };
    const twice = [_]api.ListUnit{
        .{ .profile = .marine, .models = models, .upgrades = &.{ own, own } },
    };
    for ([_][]const api.ListUnit{ &foreign, &twice }) |units| {
        try std.testing.expectEqualStrings("units", check(input("A", .terran, units)).?.field);
    }

    var wrong = list;
    wrong.faction_card = .khalai;
    try std.testing.expectEqualStrings("faction_card", check(wrong).?.field);
    wrong = list;
    wrong.tactical_cards = &.{.gateway};
    try std.testing.expectEqualStrings("tactical_cards", check(wrong).?.field);
    const many: [tactical_cards_max + 1]data.TacticalCardId = @splat(.barracks);
    wrong.tactical_cards = &many;
    try std.testing.expectEqualStrings("tactical_cards", check(wrong).?.field);
    wrong = list;
    wrong.creep_card = .malignant_creep;
    try std.testing.expectEqualStrings("creep_card", check(wrong).?.field);
}

test "minerals is the sum of the units' costs" {
    const units = [_]api.ListUnit{
        .{ .profile = .marine, .models = data.units[0].composition[0].models },
        .{ .profile = .marauder, .models = data.units[1].composition[0].models },
    };
    const expected = @as(u32, data.units[0].composition[0].cost_minerals) +
        data.units[1].composition[0].cost_minerals;
    try std.testing.expectEqual(expected, minerals(&units));
}
