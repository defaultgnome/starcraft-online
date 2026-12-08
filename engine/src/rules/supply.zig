//! Supply of Units and players (rules 6, 8.3).

const std = @import("std");
const data = @import("data");
const characteristics = @import("characteristics.zig");
const content = @import("../content.zig");
const game = @import("../game.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const lists = @import("../lists.zig");
const loadout = @import("loadout.zig");
const game_view = @import("../game_view.zig");
const GameView = game_view.GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;

/// The Current Supply Value: the card's bracket for the Models left. A Unit in Reserves has one
/// too.
pub fn currentSupply(reader: *const Reader, id: ids.UnitId) u8 {
    const model_count = reader.unit(id).modelCount();
    if (model_count == 0) return 0;
    return lists.bracketSupply(reader.profile(id), model_count);
}

/// What the Unit takes from the Supply Pool, on the battlefield or to deploy (R-086): its Current
/// Supply Value unless an upgrade says otherwise.
pub fn poolSupply(reader: *const Reader, id: ids.UnitId) u8 {
    const unit = reader.unit(id);
    const model_count = unit.modelCount();
    if (model_count == 0) return 0;
    const carried = loadout.loadout(reader.profile(id), unit.upgrades, model_count);
    return carried.pool_supply orelse currentSupply(reader, id);
}

/// The Mission's last Round; with no Mission, the last any game has.
pub fn isFinalRound(view: *const GameView) bool {
    const id = view.mission orelse return view.round >= game_view.round_count_max;
    return view.round >= content.missionCard(view.rules_version, id).game_length_rounds;
}

/// Null is unlimited: the final Round, or no Mission yet.
pub fn supplyPool(view: *const GameView) ?u16 {
    const id = view.mission orelse return null;
    const mission = content.missionCard(view.rules_version, id);
    if (isFinalRound(view)) return null;
    const later_rounds: u16 = view.round -| 1;
    return mission.starting_supply + later_rounds * mission.supply_escalation;
}

/// The Pool less what the player's Units on the battlefield take from it; null is unlimited.
pub fn availableSupply(reader: *const Reader, player: ids.PlayerId) ?i32 {
    var available: i32 = supplyPool(reader.view) orelse return null;
    for (reader.view.units) |unit| {
        if (unit.owner != player or !unit.onBattlefield()) continue;
        available -= poolSupply(reader, unit.id);
    }
    return available;
}

/// The Unit's Supply exceeds that of all the enemies it is Engaged with together (8.5.4).
pub fn tacticalMass(reader: *const Reader, id: ids.UnitId) bool {
    const board = reader.loadBoard();
    var engaged_supply: u32 = 0;
    for (reader.view.units) |other| {
        if (other.owner == reader.owner(id)) continue;
        if (!geometry.engagement.unitsEngaged(board, id, other.id)) continue;
        engaged_supply += disengageSupply(reader, other.id);
    }
    return disengageSupply(reader, id) > engaged_supply;
}

/// The Supply a Unit contests Mission Markers and completes objectives with. `mission_bonus`
/// is what the Mission itself adds; the floor comes after every addition (R-112).
pub fn objectiveSupply(reader: *const Reader, id: ids.UnitId, mission_bonus: u8) u16 {
    var question: characteristics.Question = .{ .objective_supply = .{ .unit = id } };
    characteristics.ask(reader, id, &question);
    var asked = question.objective_supply;
    asked.bonus +|= mission_bonus;
    return withBonus(currentSupply(reader, id), asked);
}

/// Part 11: BURROWED counts as Supply 0 for Disengage checks.
fn disengageSupply(reader: *const Reader, id: ids.UnitId) u16 {
    if (reader.unit(id).statuses.burrowed) return 0;
    var question: characteristics.Question = .{ .disengage_supply = .{ .unit = id } };
    characteristics.ask(reader, id, &question);
    return withBonus(currentSupply(reader, id), question.disengage_supply);
}

fn withBonus(printed: u8, asked: characteristics.SupplyBonus) u16 {
    const changed = @max(@as(i32, printed) + asked.bonus, asked.floor);
    return @intCast(std.math.clamp(changed, 0, std.math.maxInt(u16)));
}

const Fixture = struct {
    units: [3]Unit,
    view: GameView,
    arena: std.heap.ArenaAllocator,
    scratch: @import("../query/Scratch.zig"),

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        fixture.units = .{
            try fixture.unit(1, 0, .marine, 9, 1000),
            try fixture.unit(2, 1, .marine, 6, 1150),
            try fixture.unit(3, 0, .marine, 6, 3000),
        };
        fixture.view = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &fixture.units,
            .decisions = &.{},
            .mission = .frontlines,
        };
    }

    /// A column of Models at `x`.
    fn unit(
        fixture: *Fixture,
        id: ids.UnitId,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        model_count: u8,
        x: i32,
    ) !Unit {
        const Model = @import("../unit.zig").Model;
        const models = try fixture.arena.allocator().alloc(Model, model_count);
        for (models, 0..) |*model, index| {
            model.* = .{
                .position = .{ .x = x, .y = 500 + @as(i32, @intCast(index)) * 150 },
                .base = .{ .circle = .{ .radius = 63 } },
                .damage = 0,
            };
        }
        return .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
        };
    }

    fn reader(fixture: *Fixture) Reader {
        fixture.scratch = .{ .arena = fixture.arena.allocator() };
        return .{
            .view = &fixture.view,
            .arena = fixture.arena.allocator(),
            .scratch = &fixture.scratch,
        };
    }
};

test "Marines at 9, 6 and 3 Models have Supply 2, 1 and 0" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const models = fixture.units[0].models;
    try std.testing.expectEqual(2, currentSupply(&reader, 1));
    fixture.units[0].models = models[0..6];
    try std.testing.expectEqual(1, currentSupply(&reader, 1));
    fixture.units[0].models = models[0..3];
    try std.testing.expectEqual(0, currentSupply(&reader, 1));
}

test "R-086 Advanced Medic Facilities counts as 0 against the Pool only" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    fixture.units[0].profile = .medic;
    fixture.units[0].models = fixture.units[0].models[0..3];
    const printed = currentSupply(&reader, 1);
    try std.testing.expect(printed > 0);
    fixture.units[0].upgrades = &.{.advanced_medic_facilities};
    try std.testing.expectEqual(printed, currentSupply(&reader, 1));
    try std.testing.expectEqual(0, poolSupply(&reader, 1));
    // Only this player's Marines take from the Pool of 6.
    try std.testing.expectEqual(5, availableSupply(&reader, 0));
}

test "a Unit that never deployed has the Supply of its starting Models" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try game.handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{.{
            .id = 1,
            .owner = 0,
            .profile = .marine,
            .deployed = false,
            .models = &.{},
            .model_count_starting = 9,
        }},
    }, .current, 42);
    const reader: Reader = .{ .view = &state.public, .arena = arena.allocator() };
    try std.testing.expectEqual(2, currentSupply(&reader, 1));
    try std.testing.expectEqual(2, poolSupply(&reader, 1));
}

test "the Pool grows each Round and is unlimited in the final one" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    // Frontlines: 6, then 2 more each Round, over 5 Rounds.
    try std.testing.expectEqual(6, supplyPool(&fixture.view));
    fixture.view.round = 4;
    try std.testing.expectEqual(12, supplyPool(&fixture.view));
    fixture.view.round = 5;
    try std.testing.expectEqual(null, supplyPool(&fixture.view));
    fixture.view.round = 1;
    fixture.view.mission = null;
    try std.testing.expectEqual(null, supplyPool(&fixture.view));
}

test "Available Supply leaves out Reserves, destroyed Units and the opponent" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    try std.testing.expectEqual(3, availableSupply(&reader, 0));
    try std.testing.expectEqual(5, availableSupply(&reader, 1));
    fixture.units[2].deployed = false;
    try std.testing.expectEqual(4, availableSupply(&reader, 0));
    try std.testing.expectEqual(1, currentSupply(&reader, 3));
    fixture.view.round = 5;
    try std.testing.expectEqual(null, availableSupply(&reader, 0));
}

test "Tactical Mass needs more Supply than the engaged enemies, and BURROWED has none" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    try std.testing.expect(tacticalMass(&reader, 1));
    try std.testing.expect(!tacticalMass(&reader, 2));
    // Nobody to outweigh: any Supply does.
    try std.testing.expect(tacticalMass(&reader, 3));
    fixture.units[0].statuses.burrowed = true;
    try std.testing.expect(!tacticalMass(&reader, 1));
    try std.testing.expect(tacticalMass(&reader, 2));
}
