//! A started table as an engine game: both lists, their Draft cards, the table's map and the seed.

const std = @import("std");
const api = @import("api");
const data = @import("data");
const engine = @import("engine");
const games = @import("../store/games.zig");
const rules = @import("../lists/validate.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.room);

pub const BuildError = engine.NewGameError || error{
    /// A list lacks its Faction Card or its 2 Mission and 2 Deployment Cards.
    ListIncomplete,
    /// The map does not suit every Deployment Card the Draft could pick.
    MapDoesNotFit,
};

/// The Setup of a game between `players`, in seat order, on `map_id`, that `engine.newGame`
/// accepts. The Setup borrows the lists' slices.
pub fn build(
    arena: Allocator,
    players: [2]api.ArmyList,
    limits: api.Limits,
    map_id: api.MapId,
    seed: u64,
) BuildError!engine.Setup {
    var armies: [2]engine.lists.List = undefined;
    for (&armies, players) |*army, list| {
        army.* = try engineList(arena, list) orelse return error.ListIncomplete;
    }
    const cards = cardsOf(armies) orelse return error.ListIncomplete;
    const map = data.maps[@backingInt(map_id)];
    const battlefield = try engine.Battlefield.fromMap(arena, map);
    var setup = try engine.setup_build.fromLists(arena, battlefield, armies, cards, .open);
    switch (rules.toEngine(limits)) {
        .scale => {},
        .custom => |custom| {
            setup.minerals_max = custom.minerals_max;
            setup.gas_max = custom.gas_max;
        },
    }
    _ = engine.newGame(arena, setup, .current, seed) catch |err| switch (err) {
        error.MapSizeMismatch,
        error.MissionCardWrongScale,
        error.MarkerOnImpassable,
        => return error.MapDoesNotFit,
        else => return err,
    };
    return setup;
}

/// The State a stored game begins with, at its first Decision. It borrows the Setup parsed into
/// `setup_arena`, which must outlive it. `error.Corrupt`: the stored Setup, rules version or seed
/// no longer loads.
pub fn open(
    setup_arena: Allocator,
    game_arena: Allocator,
    game_id: api.GameId,
    stored: games.StoredGame,
) error{ Corrupt, OutOfMemory }!engine.State {
    const text = stored.setup_json orelse return error.Corrupt;
    const setup = std.json.parseFromSliceLeaky(
        engine.Setup,
        setup_arena,
        text,
        .{ .allocate = .alloc_always },
    ) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        log.warn("game {d}: its stored Setup does not parse: {t}", .{ game_id, err });
        return error.Corrupt;
    };
    const version = for (std.enums.values(engine.RulesVersion)) |version| {
        if (std.mem.eql(u8, version.label(), stored.rules_version)) break version;
    } else return error.Corrupt;
    const seed = try engineSeed(stored.seed);
    const opened = engine.newGame(game_arena, setup, version, seed) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        log.warn("game {d}: its stored Setup is refused: {t}", .{ game_id, err });
        return error.Corrupt;
    };
    return opened.state;
}

/// The engine's list for a stored one; null without a Faction Card.
pub fn engineList(arena: Allocator, list: api.ArmyList) Allocator.Error!?engine.lists.List {
    const faction_card = list.faction_card orelse return null;
    const units = try arena.alloc(engine.lists.ListUnit, list.units.len);
    for (units, list.units) |*unit, given| {
        unit.* = .{ .profile = given.profile, .models = given.models, .upgrades = given.upgrades };
    }
    return .{
        .faction_card = faction_card,
        .tactical_cards = list.tactical_cards,
        .creep_card = list.creep_card,
        .virus_card = list.virus_card,
        .units = units,
        .mission_cards = list.mission_cards,
        .deployment_cards = list.deployment_cards,
    };
}

/// The Draft from each list's own cards, by seat (rules 9.2).
fn cardsOf(armies: [2]engine.lists.List) ?engine.Setup.CardChoice {
    const count = engine.lists.draft_cards_per_kind;
    var missions: [2][count]data.MissionCardId = undefined;
    var deployments: [2][count]data.DeploymentCardId = undefined;
    for (armies, 0..) |army, seat| {
        if (army.mission_cards.len != count) return null;
        if (army.deployment_cards.len != count) return null;
        @memcpy(&missions[seat], army.mission_cards);
        @memcpy(&deployments[seat], army.deployment_cards);
    }
    return .{ .draft = .{ .missions = missions, .deployments = deployments } };
}

/// The engine's seed: the first 8 bytes of the game's stored seed, little-endian
/// (ARCHITECTURE §6.5).
pub fn engineSeed(blob: []const u8) error{Corrupt}!u64 {
    if (blob.len < 8) return error.Corrupt;
    return std.mem.readInt(u64, blob[0..8], .little);
}

fn testList(
    faction_card: api.FactionCardId,
    units: []const api.ListUnit,
    missions: []const api.MissionCardId,
    deployments: []const api.DeploymentCardId,
) api.ArmyList {
    return .{
        .id = 1,
        .name = "Phalanx",
        .faction = .protoss,
        .limits = .{ .scale = .standard },
        .units = units,
        .faction_card = faction_card,
        .tactical_cards = &.{ .gateway, .nexus },
        .creep_card = null,
        .virus_card = null,
        .mission_cards = missions,
        .deployment_cards = deployments,
        .minerals = 0,
        .playable = true,
        .updated_at_s = 0,
    };
}

const test_units = [_]api.ListUnit{
    .{ .profile = .zealot, .models = 3 },
    .{ .profile = .stalker, .models = 2 },
};

test "two Standard lists build a Setup with each seat's Draft cards" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const first = testList(
        .khalai,
        &test_units,
        &.{ .supply_drop, .frontlines },
        &.{ .typhoon, .gauntlet },
    );
    const second = testList(
        .khalai,
        &test_units,
        &.{ .frontlines, .hold_position },
        &.{ .gauntlet, .breach },
    );
    const setup = try build(
        arena.allocator(),
        .{ first, second },
        .{ .scale = .standard },
        .hollowmere_divide,
        1,
    );
    const draft = setup.cards.draft;
    try std.testing.expectEqualSlices(data.MissionCardId, first.mission_cards, &draft.missions[0]);
    try std.testing.expectEqualSlices(
        data.DeploymentCardId,
        second.deployment_cards,
        &draft.deployments[1],
    );
    try std.testing.expectEqual(@as(usize, 4), setup.units.len);
    try std.testing.expectEqual(null, setup.minerals_max);
}

test "every Deployment Card fits every shipped map of its size" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for (data.deployment_cards) |card| {
        const standard = card.engagement_scale == .standard;
        const list = testList(
            .khalai,
            &test_units,
            if (standard) &.{ .supply_drop, .frontlines } else &.{
                .supply_drop_skirmish,
                .frontlines_skirmish,
            },
            if (standard)
                &.{ card.id, if (card.id == .typhoon) .gauntlet else .typhoon }
            else
                &.{ card.id, if (card.id == .frontier) .power_lines else .frontier },
        );
        const limits: api.Limits = .{ .scale = card.engagement_scale };
        var fitted: usize = 0;
        for (std.enums.values(api.MapId)) |map_id| {
            const width = data.maps[@backingInt(map_id)].width;
            if (width != @as(i32, card.battlefield_width_inches) * 100) continue;
            _ = try build(arena.allocator(), .{ list, list }, limits, map_id, 1);
            fitted += 1;
        }
        try std.testing.expect(fitted > 0);
    }
}

test "the game is played on the table's map" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const list = testList(
        .khalai,
        &test_units,
        &.{ .supply_drop, .frontlines },
        &.{ .typhoon, .gauntlet },
    );
    const limits: api.Limits = .{ .scale = .standard };
    const setup = try build(arena.allocator(), .{ list, list }, limits, .hollowmere_divide, 1);
    try std.testing.expectEqual(1500, setup.map.terrain[0].footprint[0].x);

    const skirmish_list = testList(
        .khalai,
        &test_units,
        &.{ .supply_drop_skirmish, .frontlines_skirmish },
        &.{ .frontier, .power_lines },
    );
    const skirmish_limits: api.Limits = .{ .scale = .skirmish };
    const both = .{ skirmish_list, skirmish_list };
    const small = try build(arena.allocator(), both, skirmish_limits, .default_skirmish, 1);
    try std.testing.expectEqual(3600, small.map.width);
}

test "Skirmish cards do not fit a Standard map; a list short of cards cannot start" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const skirmish = testList(
        .khalai,
        &test_units,
        &.{ .supply_drop_skirmish, .frontlines_skirmish },
        &.{ .frontier, .power_lines },
    );
    const limits: api.Limits = .{ .scale = .skirmish };
    const standard_map: api.MapId = .hollowmere_divide;
    const both = .{ skirmish, skirmish };
    const refused = build(arena.allocator(), both, limits, standard_map, 1);
    try std.testing.expectError(error.MapDoesNotFit, refused);
    var short = skirmish;
    short.mission_cards = &.{};
    const incomplete = build(arena.allocator(), .{ short, skirmish }, limits, standard_map, 1);
    try std.testing.expectError(error.ListIncomplete, incomplete);
}

test "a Custom table refuses Mission Cards that are not the map's scale" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Standard Deployment Cards match the map; the Skirmish Mission Cards do not (R-011).
    const mixed = testList(
        .khalai,
        &test_units,
        &.{ .supply_drop_skirmish, .frontlines_skirmish },
        &.{ .typhoon, .gauntlet },
    );
    const limits: api.Limits = .{ .custom = .{ .minerals_max = 1000, .gas_max = 100 } };
    const refused = build(arena.allocator(), .{ mixed, mixed }, limits, .hollowmere_divide, 1);
    try std.testing.expectError(error.MapDoesNotFit, refused);
}

test "the engine seed is the first 8 bytes, little-endian" {
    const blob = [_]u8{ 1, 2, 0, 0, 0, 0, 0, 0, 9 };
    try std.testing.expectEqual(@as(u64, 0x0201), try engineSeed(&blob));
    try std.testing.expectError(error.Corrupt, engineSeed(blob[0..7]));
}
