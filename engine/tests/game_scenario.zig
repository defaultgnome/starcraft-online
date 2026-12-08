//! A game set up by hand: Units where a test wants them, then real commands through `step`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const Point = engine.geometry.Point;

pub const GameScenario = struct {
    arena: std.heap.ArenaAllocator,
    /// What `step` builds Boards in, and resets after each command.
    step_scratch: std.heap.ArenaAllocator = .init(std.testing.allocator),
    /// What `reader` builds Boards in, over `arena`: set when asked, as a Scenario may move.
    scratch: engine.Scratch = .{ .arena = .failing },
    state: engine.State,

    /// Round 1, Movement Phase, no Units and no Decision pending.
    pub fn init(map: engine.Battlefield) GameScenario {
        return .{
            .arena = .init(std.testing.allocator),
            .state = .{
                .seed = 0,
                .prng = .init(0),
                .public = .{
                    .rules_version = .current,
                    .round = 1,
                    .phase = .movement,
                    .map = map,
                    .units = &.{},
                    .decisions = &.{},
                },
            },
        };
    }

    pub fn deinit(s: *GameScenario) void {
        s.step_scratch.deinit();
        s.arena.deinit();
    }

    /// Runs `lookup` in place of the engine's own abilities, for passives and the abilities
    /// commanded alike. Ids it does not override should fall back to `engine.abilities.ability`.
    pub fn useAbilities(s: *GameScenario, lookup: *const engine.abilities.Lookup) void {
        s.state.lookup = lookup;
    }

    /// A Unit of `model_count` Models waiting in Reserves. Ids count up from 1.
    pub fn unit(
        s: *GameScenario,
        owner: engine.PlayerId,
        profile: data.UnitProfileId,
        model_count: u8,
        upgrades: []const data.UpgradeId,
    ) !engine.UnitId {
        const arena = s.arena.allocator();
        const held = s.state.public.units;
        const id: engine.UnitId = @intCast(held.len + 1);
        const card = &data.units[@backingInt(profile)];
        const radius = engine.geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
        const models = try arena.alloc(engine.Model, model_count);
        @memset(models, .{
            .position = .{ .x = 0, .y = 0 },
            .base = .{ .circle = .{ .radius = radius } },
            .damage = 0,
        });
        const units = try arena.alloc(engine.Unit, held.len + 1);
        @memcpy(units[0..held.len], held);
        units[held.len] = .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = false,
            .models = models,
            .upgrades = try arena.dupe(data.UpgradeId, upgrades),
        };
        s.state.public.units = units;
        return id;
    }

    /// Deploys the Unit, one position per Model.
    pub fn place(s: *GameScenario, id: engine.UnitId, positions: []const Point) !void {
        var deployed = s.state.public.findUnit(id).?.*;
        std.debug.assert(positions.len == deployed.models.len);
        const models = try s.arena.allocator().dupe(engine.Model, deployed.models);
        for (models, positions) |*model, position| model.position = position;
        deployed.models = models;
        deployed.deployed = true;
        try s.apply(.{ .unit_deployed = deployed });
    }

    pub fn phase(s: *GameScenario, round: u8, next: engine.Phase) !void {
        try s.apply(.{ .phase_started = .{ .round = round, .phase = next } });
    }

    pub fn decide(s: *GameScenario, decision: engine.Decision) !void {
        try s.apply(.{ .decision_pushed = decision });
    }

    pub fn apply(s: *GameScenario, event: engine.Event) !void {
        s.scratch.forget();
        try engine.apply(s.arena.allocator(), &s.state.public, event);
    }

    pub fn command(
        s: *GameScenario,
        player: engine.PlayerId,
        sent: engine.Command,
    ) !engine.StepResult {
        s.scratch.forget();
        return engine.step(s.arena.allocator(), &s.step_scratch, &s.state, player, sent);
    }

    pub fn seed(s: *GameScenario, value: u64) void {
        s.state.seed = value;
        s.state.prng = .init(value);
    }

    /// The next rolls come up with these faces, then the PRNG is asked again.
    pub fn forceDice(s: *GameScenario, faces: []const engine.Event.DieFace) !void {
        s.state.forced_dice = try s.arena.allocator().dupe(engine.Event.DieFace, faces);
    }

    pub fn reader(s: *GameScenario) engine.Reader {
        s.scratch.arena = s.arena.allocator();
        return .{
            .view = &s.state.public,
            .arena = s.arena.allocator(),
            .scratch = &s.scratch,
            .lookup = s.state.lookup,
        };
    }
};

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn column(x: i32, y: i32) [2]Point {
    return .{ .{ .x = x, .y = y }, .{ .x = x, .y = y + 200 } };
}

test "units are numbered, wait in Reserves and deploy where placed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    try std.testing.expectEqual(1, marines);
    try std.testing.expectEqual(2, marauders);
    try std.testing.expect(!s.reader().onBattlefield(marines));

    try s.place(marines, &column(1000, 1000));
    try std.testing.expect(s.reader().onBattlefield(marines));
    try std.testing.expectEqual(1200, s.state.public.findUnit(marines).?.models[1].position.y);
}

test "commands go through step, with the Decision the test pushes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.seed(7);
    try s.phase(2, .assault);
    try s.decide(.{ .activation = .{ .player = 1 } });
    const early = try s.command(0, .pass);
    try std.testing.expectEqual(engine.Rejection.not_your_decision, early.rejected);
    try s.forceDice(&.{ 6, 1 });
    try std.testing.expectEqualSlices(engine.Event.DieFace, &.{ 6, 1 }, s.state.forced_dice);
    const conceded = try s.command(0, .concede);
    try std.testing.expectEqual(1, conceded.accepted.len);
    try std.testing.expectEqual(2, s.state.public.round);
}

test "Reader: range is between any Models, and a Unit is within range of itself" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    const reserves = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(marauders, &column(2000, 1000));
    const reader = s.reader();
    // 10 inches between centres, less the two Base radii.
    try std.testing.expect(reader.unitWithin(marines, marauders, 1000));
    try std.testing.expect(!reader.unitWithin(marines, marauders, 800));
    try std.testing.expect(reader.unitWithin(marines, marines, 0));
    try std.testing.expect(!reader.unitWithin(marines, reserves, 8000));
    try std.testing.expect(!reader.unitWithin(reserves, reserves, 0));
}

test "Reader: a Unit is Engaged only with an enemy in Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const friends = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(friends, &column(1150, 1000));
    const reader = s.reader();
    try std.testing.expect(!reader.engaged(marines));
    try s.place(marauders, &column(850, 1000));
    try std.testing.expect(reader.engaged(marines));
    try std.testing.expect(reader.engaged(marauders));
    try std.testing.expect(!reader.engaged(friends));
}

test "Reader: within 4 inches of any Model, a HIDDEN Unit is seen at any of them" {
    const wall: []const Point = &.{
        .{ .x = 1130, .y = 800 },  .{ .x = 1170, .y = 800 },
        .{ .x = 1170, .y = 1200 }, .{ .x = 1130, .y = 1200 },
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{});
    const behind = try s.unit(1, .marauder, 1, &.{});
    const hidden = try s.unit(1, .marauder, 2, &.{});
    try s.place(marine, &.{.{ .x = 1000, .y = 1000 }});
    try s.place(behind, &.{.{ .x = 1300, .y = 1000 }});
    try std.testing.expect(!s.reader().unitVisible(marine, behind));
    // One Model behind the wall within 4 inches, one in the open about 5 inches away.
    try s.place(hidden, &.{ .{ .x = 1300, .y = 1000 }, .{ .x = 1000, .y = 1620 } });
    try s.apply(.{ .status_changed = .{ .unit = hidden, .status = .hidden, .on = true } });
    try std.testing.expect(s.reader().unitVisible(marine, hidden));
}

test "Reader: a HIDDEN Unit is Visible only within 4 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const near = try s.unit(1, .marauder, 2, &.{});
    const far = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(near, &column(1000, 1600));
    try s.place(far, &column(2000, 1000));
    const reader = s.reader();
    const first: engine.Event.ModelRef = .{ .unit = marines, .model = 0 };
    try std.testing.expect(reader.unitVisible(marines, far));
    try std.testing.expect(reader.modelVisible(first, far));
    try s.apply(.{ .status_changed = .{ .unit = near, .status = .hidden, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = far, .status = .hidden, .on = true } });
    try std.testing.expect(reader.unitVisible(marines, near));
    try std.testing.expect(!reader.unitVisible(marines, far));
    try std.testing.expect(!reader.modelVisible(first, far));
}
