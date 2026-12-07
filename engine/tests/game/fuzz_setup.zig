//! The games the fuzzer plays: fixed legal Army Lists on the proving ground, with the cards,
//! the Draft and the Roster picked by the seed.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const proving_ground = @import("../maps/proving_ground.zig");

const terrans: engine.lists.List = .{
    .faction_card = .terran_armed_forces,
    .tactical_cards = &.{ .barracks, .barracks, .barracks, .factory, .vanadium_plating },
    .units = &.{
        .{ .profile = .marine, .models = 9, .upgrades = &.{ .agg_12, .rocket_launcher } },
        .{ .profile = .marauder, .models = 2 },
        .{ .profile = .marauder, .models = 4, .upgrades = &.{.kinetic_foam} },
        .{ .profile = .siege_tank, .models = 1, .upgrades = &.{.coordinated_strike} },
        .{ .profile = .medic, .models = 3 },
        .{ .profile = .raven, .models = 1 },
    },
};

const zerg: engine.lists.List = .{
    .faction_card = .zerg_swarm,
    .creep_card = .accelerating_creep,
    .tactical_cards = &.{ .spawning_pool, .spawning_pool, .hydralisk_den, .hydralisk_den },
    .units = &.{
        .{ .profile = .zergling, .models = 12, .upgrades = &.{.adrenal_glands} },
        .{ .profile = .roach, .models = 3 },
        .{ .profile = .ravager, .models = 2 },
        .{ .profile = .hydralisk, .models = 4 },
        .{ .profile = .queen, .models = 1 },
    },
};

const protoss: engine.lists.List = .{
    .faction_card = .khalai,
    .tactical_cards = &.{ .gateway, .gateway, .gateway, .forge, .forge },
    .units = &.{
        .{ .profile = .zealot, .models = 3 },
        .{ .profile = .zealot, .models = 3 },
        .{ .profile = .adept, .models = 4 },
        .{ .profile = .stalker, .models = 2 },
        .{ .profile = .praetor_guard, .models = 3 },
        .{ .profile = .artanis, .models = 1 },
    },
};

/// Above what any of the lists costs.
const list_minerals_max = 10_000;

const armies = [_]engine.lists.List{ terrans, zerg, protoss };

/// The proving ground without its IMPASSABLE block, which sits where most cards print Marker 5.
const open_centre: engine.Battlefield = .{
    .width = proving_ground.battlefield.width,
    .height = proving_ground.battlefield.height,
    .terrain = proving_ground.battlefield.terrain[0 .. proving_ground.battlefield.terrain.len - 1],
};

/// Allocated in `arena`; the same seed gives the same Setup.
pub fn setupFor(arena: std.mem.Allocator, seed: u64) !engine.Setup {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    const first = random.uintLessThan(usize, armies.len);
    const second = random.uintLessThan(usize, armies.len);
    const cards = if (random.boolean()) fixedCards(random) else draftedCards(random);
    var setup = try engine.setup_build.fromLists(
        arena,
        mapFor(cards),
        .{ armies[first], armies[second] },
        cards,
        if (random.boolean()) .open else .closed,
    );
    // The lists are fixed; their cost is not what is being tested.
    setup.minerals_max = list_minerals_max;
    return setup;
}

/// The whole proving ground when no card of the game prints a Marker on its IMPASSABLE block.
fn mapFor(cards: engine.Setup.CardChoice) engine.Battlefield {
    switch (cards) {
        .fixed => |fixed| switch (fixed.deployment) {
            .one_bridge_too_close, .proving_grounds => return proving_ground.battlefield,
            else => return open_centre,
        },
        .draft => return open_centre,
    }
}

fn fixedCards(random: std.Random) engine.Setup.CardChoice {
    return .{ .fixed = .{
        .mission = random.enumValue(data.MissionCardId),
        .deployment = random.enumValue(data.DeploymentCardId),
        .red = random.uintLessThan(engine.PlayerId, engine.player_count),
    } };
}

fn draftedCards(random: std.Random) engine.Setup.CardChoice {
    var draft: engine.Setup.Draft = undefined;
    for (&draft.missions, &draft.deployments) |*missions, *deployments| {
        missions.* = twoOf(random, data.MissionCardId);
        deployments.* = twoOf(random, data.DeploymentCardId);
    }
    return .{ .draft = draft };
}

fn twoOf(random: std.Random, comptime Id: type) [2]Id {
    var all = std.enums.values(Id)[0..std.enums.values(Id).len].*;
    random.shuffle(Id, &all);
    return .{ all[0], all[1] };
}
