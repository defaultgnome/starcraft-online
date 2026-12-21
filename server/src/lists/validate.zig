//! Input checks and list legality.

const std = @import("std");
const api = @import("api");
const data = @import("data");
const engine = @import("engine");
const game_setup = @import("../rooms/setup.zig");
const Allocator = std.mem.Allocator;

pub const name_bytes_max = api.list_name_bytes_max;
pub const units_max = api.saved_list_units_max;
pub const tactical_cards_max = api.saved_list_tactical_cards_max;
pub const minerals_limit_max = api.list_minerals_max;
pub const gas_limit_max = api.list_gas_max;

comptime {
    std.debug.assert(minerals_limit_max <= std.math.maxInt(u16));
    std.debug.assert(gas_limit_max <= std.math.maxInt(u16));
}

const limits_message = std.fmt.comptimePrint(
    "Set a Minerals limit from 1 to {d} and a Vespene Gas limit from 0 to {d}.",
    .{ minerals_limit_max, gas_limit_max },
);
const cards_message = std.fmt.comptimePrint(
    "A list holds at most {d} Mission Cards and {d} Deployment Cards.",
    .{ engine.lists.draft_cards_per_kind, engine.lists.draft_cards_per_kind },
);

const name_message = std.fmt.comptimePrint(
    "Name the list with 1 to {d} bytes.",
    .{name_bytes_max},
);
const units_message = std.fmt.comptimePrint("A list holds at most {d} units.", .{units_max});

/// Why an input is refused: the message and request field of a `Failure`.
pub const Problem = struct { message: []const u8, field: []const u8 };

/// Null when the input may be stored: every id exists for what holds it. Whether the army obeys
/// the rules (slots, uniqueness, required Faction Card) is `legality`'s question.
pub fn check(input_list: api.ListInput) ?Problem {
    if (input_list.name.len == 0 or input_list.name.len > name_bytes_max) {
        return .{ .message = name_message, .field = "name" };
    }
    if (!limitsInRange(input_list.limits)) {
        return .{ .message = limits_message, .field = "limits" };
    }
    // No Units at all is the builder's to warn about; a list in progress saves.
    if (input_list.units.len > units_max) {
        return .{ .message = units_message, .field = "units" };
    }
    for (input_list.units) |unit| {
        const card = data.units[@backingInt(unit.profile)];
        if (card.faction != input_list.faction and !infestedTerran(input_list, card)) {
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

/// ASHES OF THE UED: the list's Faction Card lets in this Terran Unit.
fn infestedTerran(list: api.ListInput, card: data.UnitProfile) bool {
    const id = list.faction_card orelse return false;
    return engine.lists.infestedTerran(&data.faction_cards[@backingInt(id)], &card);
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
    if (list.virus_card != null and list.faction != .zerg) {
        return .{ .message = "Only Zerg lists take a Virus Card.", .field = "virus_card" };
    }
    // Fewer than 2 may be saved: the builder saves drafts. `legality` asks for exactly 2.
    const cards_max = engine.lists.draft_cards_per_kind;
    if (list.mission_cards.len > cards_max) {
        return .{ .message = cards_message, .field = "mission_cards" };
    }
    if (list.deployment_cards.len > cards_max) {
        return .{ .message = cards_message, .field = "deployment_cards" };
    }
    return null;
}

/// A scale is always in range; Custom limits must fit what a table and the engine hold.
pub fn limitsInRange(limits: api.Limits) bool {
    return switch (limits) {
        .scale => true,
        .custom => |custom| custom.minerals_max >= 1 and
            custom.minerals_max <= minerals_limit_max and custom.gas_max <= gas_limit_max,
    };
}

/// For limits that passed `limitsInRange`.
pub fn toEngine(limits: api.Limits) engine.lists.TableSettings {
    return switch (limits) {
        .scale => |scale| .{ .scale = scale },
        .custom => |custom| .{ .custom = .{
            .minerals_max = @intCast(@min(custom.minerals_max, minerals_limit_max)),
            .gas_max = @intCast(@min(custom.gas_max, gas_limit_max)),
        } },
    };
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

/// The list's problems under the limits it was built for (rules 9.1, 9.2).
pub fn legality(arena: Allocator, list: api.ArmyList) Allocator.Error!api.ListValidation {
    return legalityUnder(arena, list, list.limits);
}

/// Whether the list may sit at a table with `table` limits on `map`. At a scale table the list
/// must be built for that scale; at a Custom table any list legal under the table's limits fits
/// if its draft cards are the scale of the map (R-011).
pub fn fitsTable(
    arena: Allocator,
    list: api.ArmyList,
    table: api.Limits,
    map: data.MapId,
) Allocator.Error!bool {
    if (!list.playable) return false;
    switch (table) {
        .scale => |scale| switch (list.limits) {
            .scale => |own| if (own != scale) return false,
            .custom => return false,
        },
        .custom => {
            const scale = mapScale(map) orelse return false;
            for (list.mission_cards) |id| {
                if (data.mission_cards[@backingInt(id)].engagement_scale != scale) return false;
            }
            for (list.deployment_cards) |id| {
                if (data.deployment_cards[@backingInt(id)].engagement_scale != scale) return false;
            }
        },
    }
    return (try legalityUnder(arena, list, table)).legal;
}

/// The Engagement Scale whose Deployment Cards print the map's size (R-011). Null when none does,
/// so no Custom list fits that map.
fn mapScale(map: data.MapId) ?data.EngagementScale {
    const size = data.maps[@backingInt(map)];
    const per_inch = engine.geometry.limits.units_per_inch;
    for (data.deployment_cards) |card| {
        if (@as(i32, card.battlefield_width_inches) * per_inch != size.width) continue;
        if (@as(i32, card.battlefield_height_inches) * per_inch != size.height) continue;
        return card.engagement_scale;
    }
    return null;
}

fn legalityUnder(
    arena: Allocator,
    list: api.ArmyList,
    limits: api.Limits,
) Allocator.Error!api.ListValidation {
    const army = try game_setup.engineList(arena, list) orelse {
        const problems = try arena.dupe([]const u8, &.{"Choose a Faction Card."});
        return .{ .legal = false, .problems = problems };
    };
    const report = try engine.lists.validate(arena, army, .current, toEngine(limits));
    const problems = try arena.alloc([]const u8, report.violations.len);
    for (problems, report.violations) |*problem, violation| problem.* = violation.rule.message();
    return .{ .legal = problems.len == 0, .problems = problems };
}

const Case = struct { input: api.ListInput, field: ?[]const u8 };

test "inputs are refused by field" {
    const min = data.units[0].composition[0].models;
    const long: [name_bytes_max + 1]u8 = @splat('a');
    const one = [_]api.ListUnit{.{ .profile = .marine, .models = min }};
    const few = [_]api.ListUnit{.{ .profile = .marine, .models = min - 1 }};
    const between = [_]api.ListUnit{.{ .profile = .marine, .models = min + 1 }};
    const full: [units_max]api.ListUnit = @splat(one[0]);
    const over: [units_max + 1]api.ListUnit = @splat(one[0]);
    const cases = [_]Case{
        .{ .input = input("A", .terran, &one), .field = null },
        .{ .input = input(long[0..name_bytes_max], .terran, &full), .field = null },
        .{ .input = input("", .terran, &one), .field = "name" },
        .{ .input = input(&long, .terran, &one), .field = "name" },
        .{ .input = input("A", .terran, &.{}), .field = null },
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

test "ASHES OF THE UED: a Zerg list with Stukov's Forces takes a Goliath" {
    const goliath = [_]api.ListUnit{.{ .profile = .goliath, .models = 1 }};
    var list = input("A", .zerg, &goliath);
    try std.testing.expectEqualStrings("units", check(list).?.field);
    list.faction_card = .stukovs_forces;
    try std.testing.expectEqual(null, check(list));
    const marine = [_]api.ListUnit{.{ .profile = .marine, .models = 6 }};
    list.units = &marine;
    try std.testing.expectEqualStrings("units", check(list).?.field);
}

fn input(name: []const u8, faction: api.Faction, units: []const api.ListUnit) api.ListInput {
    return .{ .name = name, .faction = faction, .limits = .{ .scale = .skirmish }, .units = units };
}

fn armyList(limits: api.Limits) api.ArmyList {
    return .{
        .id = 1,
        .name = "Raiders",
        .faction = .terran,
        .limits = limits,
        .units = &.{.{ .profile = .marine, .models = 6 }},
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{},
        .creep_card = null,
        .virus_card = null,
        .mission_cards = &.{ .supply_drop_skirmish, .frontlines_skirmish },
        .deployment_cards = &.{ .frontier, .power_lines },
        .minerals = 170,
        .playable = true,
        .updated_at_s = 0,
    };
}

test "Custom limits and Draft cards are refused by field" {
    const units = [_]api.ListUnit{.{ .profile = .marine, .models = 6 }};
    var list = input("A", .terran, &units);
    const custom = [_]api.Limits{
        .{ .custom = .{ .minerals_max = 1, .gas_max = 0 } },
        .{ .custom = .{ .minerals_max = minerals_limit_max, .gas_max = gas_limit_max } },
    };
    for (custom) |limits| {
        list.limits = limits;
        try std.testing.expectEqual(null, check(list));
    }
    const refused = [_]api.Limits{
        .{ .custom = .{ .minerals_max = 0, .gas_max = 0 } },
        .{ .custom = .{ .minerals_max = minerals_limit_max + 1, .gas_max = 0 } },
        .{ .custom = .{ .minerals_max = 500, .gas_max = gas_limit_max + 1 } },
    };
    for (refused) |limits| {
        list.limits = limits;
        try std.testing.expectEqualStrings("limits", check(list).?.field);
    }
    list = input("A", .terran, &units);
    // Fewer than 2 may be saved; 3 may not.
    list.mission_cards = &.{.supply_drop_skirmish};
    try std.testing.expectEqual(null, check(list));
    list.mission_cards = &.{ .supply_drop, .frontlines, .hold_position };
    try std.testing.expectEqualStrings("mission_cards", check(list).?.field);
    list.mission_cards = &.{};
    list.deployment_cards = &.{ .typhoon, .gauntlet, .breach };
    try std.testing.expectEqualStrings("deployment_cards", check(list).?.field);
}

test "the API's Limits and the engine's TableSettings mean the same" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]api.Limits{
        .{ .scale = .skirmish },
        .{ .scale = .standard },
        .{ .custom = .{ .minerals_max = 1500, .gas_max = 7 } },
        .{ .custom = .{ .minerals_max = minerals_limit_max, .gas_max = gas_limit_max } },
    };
    for (cases) |limits| {
        const text = try std.json.Stringify.valueAlloc(arena, limits, .{});
        const Engine = engine.lists.TableSettings;
        const parsed = try std.json.parseFromSliceLeaky(Engine, arena, text, .{});
        try std.testing.expectEqualDeep(toEngine(limits), parsed);
        const back = try std.json.Stringify.valueAlloc(arena, parsed, .{});
        try std.testing.expectEqualStrings(text, back);
    }
}

test "legality is the engine's, with the list's own limits" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const legal = try legality(arena, armyList(.{ .scale = .skirmish }));
    try std.testing.expect(legal.legal);
    try std.testing.expectEqual(0, legal.problems.len);
    var list = armyList(.{ .scale = .skirmish });
    list.faction_card = null;
    const none = try legality(arena, list);
    try std.testing.expectEqualStrings("Choose a Faction Card.", none.problems[0]);
    list = armyList(.{ .scale = .skirmish });
    list.mission_cards = &.{};
    const short = try legality(arena, list);
    try std.testing.expect(!short.legal);
    try std.testing.expectEqualStrings("An Army List needs 2 Mission Cards.", short.problems[0]);
}

test "a list fits a table by scale, and a Custom table by its limits" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const skirmish = armyList(.{ .scale = .skirmish });
    // The shipped maps are all Standard size (54"x36").
    const map: data.MapId = .hollowmere_divide;
    try std.testing.expectEqual(.standard, mapScale(map));
    try std.testing.expect(try fitsTable(arena, skirmish, .{ .scale = .skirmish }, map));
    try std.testing.expect(!try fitsTable(arena, skirmish, .{ .scale = .standard }, map));
    // R-011: a Custom table takes a list within its limits whose cards are the map's scale.
    const roomy: api.Limits = .{ .custom = .{ .minerals_max = 500, .gas_max = 0 } };
    var wide = skirmish;
    wide.mission_cards = &.{ .supply_drop, .frontlines };
    wide.deployment_cards = &.{ .typhoon, .gauntlet };
    try std.testing.expect(try fitsTable(arena, wide, roomy, map));
    try std.testing.expect(!try fitsTable(arena, skirmish, roomy, map));
    const poor: api.Limits = .{ .custom = .{ .minerals_max = 100, .gas_max = 0 } };
    try std.testing.expect(!try fitsTable(arena, wide, poor, map));
    // A Custom list does not fit a table of a scale.
    const custom = armyList(.{ .custom = .{ .minerals_max = 500, .gas_max = 50 } });
    try std.testing.expect(!try fitsTable(arena, custom, .{ .scale = .skirmish }, map));
    var custom_wide = custom;
    custom_wide.mission_cards = wide.mission_cards;
    custom_wide.deployment_cards = wide.deployment_cards;
    try std.testing.expect(try fitsTable(arena, custom_wide, roomy, map));
    // Over gas at the table.
    var gassy = wide;
    gassy.tactical_cards = &.{.barracks};
    try std.testing.expect(!try fitsTable(arena, gassy, roomy, map));
    var unplayable = skirmish;
    unplayable.playable = false;
    try std.testing.expect(!try fitsTable(arena, unplayable, .{ .scale = .skirmish }, map));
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
    wrong = list;
    wrong.virus_card = .healing_pathogen;
    try std.testing.expectEqualStrings("virus_card", check(wrong).?.field);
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
