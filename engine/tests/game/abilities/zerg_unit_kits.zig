//! Game tests: the abilities of `abilities/zerg/unit_kits.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// A Base radius, in 1/100 inch.
fn radius(profile: data.UnitProfileId) i32 {
    const card = &data.units[@backingInt(profile)];
    return engine.geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
}

/// Player 0's turn to activate, holding the Zerg Swarm (index 0) and two Tactical Cards.
fn beginTurn(s: *GameScenario, phase: engine.Phase, second: data.TacticalCardId) !void {
    try s.deal(0, &.{
        .{ .card = .{ .faction = .zerg_swarm } },
        .{ .card = .{ .tactical = second } },
        .{ .card = .{ .tactical = .hatchery } },
    });
    try s.activation(phase, 0);
}

fn statuses(s: *GameScenario, unit: engine.UnitId) engine.Statuses {
    return s.unitOf(unit).statuses;
}

/// The Rejection of a use of an ability, or null when it was accepted.
fn refusedBy(s: *GameScenario, used: GameScenario.Use) !?engine.Rejection {
    return switch (try s.use(used)) {
        .accepted => null,
        .rejected => |why| why,
    };
}

fn burrowed(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .burrowed, .on = true } });
}

test "Burrow: an Unengaged Unit gains the Burrowed Status, and HIDDEN with it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try beginTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .ability = .burrow,
        .payment = &.{ 0, 1 },
    }));
    try expect(statuses(&s, roach).burrowed);
    try expect(statuses(&s, roach).hidden);
}

test "Burrow: a Burrowed Unit loses the Status" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try burrowed(&s, roach);
    try beginTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .ability = .burrow,
        .payment = &.{ 0, 1 },
    }));
    try expect(!statuses(&s, roach).burrowed);
    try expect(!statuses(&s, roach).hidden);
}

test "Burrow: refused while Engaged, and with a target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(1, .marine, .{
        .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)},
    });
    try beginTurn(&s, .movement, .roach_warren);
    const aimed: []const engine.Target = &.{.{ .unit = marine }};
    try expectEqual(
        .target_illegal,
        try refusedBy(&s, .{
            .unit = roach,
            .ability = .burrow,
            .targets = aimed,
            .payment = &.{ 0, 1 },
        }),
    );
    try expectEqual(
        .unit_engaged,
        try refusedBy(&s, .{ .unit = roach, .ability = .burrow, .payment = &.{ 0, 1 } }),
    );
    try expect(!statuses(&s, roach).burrowed);
}

test "Lie in Wait: the active, Unengaged Ground Unit gains the Burrowed Status" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try beginTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    }));
    try expect(statuses(&s, roach).burrowed);
}

test "Lie in Wait: refused for an Engaged Unit and for a Flying one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)} });
    const flyer = try s.put(0, .raven, .{ .at = &.{at(2000, 2000)} });
    try beginTurn(&s, .movement, .roach_warren);
    const engaged = try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.unit_engaged, engaged);
    const flying = try refusedBy(&s, .{
        .unit = flyer,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.target_illegal, flying);
}

test "R-111 Lie in Wait is refused for a Biological Structure" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(1000, 1000)} });
    try beginTurn(&s, .movement, .roach_warren);
    const refused = try refusedBy(&s, .{
        .unit = launcher,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.target_illegal, refused);
}

test "Nasty Surprise: the active Ground Unit loses the Burrowed Status, even Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)} });
    try burrowed(&s, roach);
    try beginTurn(&s, .assault, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 1 },
        .ability = .nasty_surprise,
    }));
    try expect(!statuses(&s, roach).burrowed);
    try expect(!statuses(&s, roach).hidden);
}

test "Rapid Burrowing: a friendly Ground Zerg Unit burrows, even already Activated" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try s.put(0, .queen, .{ .at = &.{at(1000, 1000)} });
    const roach = try s.put(0, .roach, .{ .at = &.{at(3000, 2000)} });
    try beginTurn(&s, .movement, .roach_warren);
    try s.apply(.{ .activation_marked = .{ .unit = roach, .phase = .movement } });
    const target: []const engine.Target = &.{.{ .unit = roach }};
    try expectEqual(null, try refusedBy(&s, .{
        .unit = queen,
        .owner = .{ .card = 0 },
        .ability = .rapid_burrowing,
        .targets = target,
    }));
    try expect(statuses(&s, roach).burrowed);
    try expect(!statuses(&s, queen).burrowed);
}

test "Rapid Burrowing: refused for an enemy, an Engaged, a non-Zerg or a Structure target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try s.put(0, .queen, .{ .at = &.{at(500, 500)} });
    const engaged = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .roach, .{ .at = &.{at(1000 + 2 * radius(.roach), 1000)} });
    const far_enemy = try s.put(1, .roach, .{ .at = &.{at(3000, 1000)} });
    const terran = try s.put(0, .marine, .{ .at = &.{at(2000, 2000)} });
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(3000, 2500)} });
    try beginTurn(&s, .movement, .roach_warren);
    for ([_]engine.UnitId{ engaged, enemy, far_enemy, terran, launcher }) |unit| {
        const target: []const engine.Target = &.{.{ .unit = unit }};
        const refused = try refusedBy(&s, .{
            .unit = queen,
            .owner = .{ .card = 0 },
            .ability = .rapid_burrowing,
            .targets = target,
        });
        try expectEqual(.target_illegal, refused);
    }
    const none = try refusedBy(&s, .{
        .unit = queen,
        .owner = .{ .card = 0 },
        .ability = .rapid_burrowing,
    });
    try expectEqual(.target_illegal, none);
}

/// Kerrigan, and an enemy `gap` 1/100 inch from her Base.
fn grip(gap: i32) !?engine.Rejection {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const x = 1000 + gap + radius(.kerrigan) + radius(.marine);
    const marine = try s.put(1, .marine, .{ .at = &.{at(x, 1000)} });
    try beginTurn(&s, .movement, .roach_warren);
    const target: []const engine.Target = &.{.{ .unit = marine }};
    const refused = try refusedBy(&s, .{
        .unit = kerrigan,
        .ability = .crushing_grip,
        .targets = target,
        .payment = &.{0},
    });
    try expectEqual(refused == null, s.reader().activatedThisPhase(marine));
    return refused;
}

test "Crushing Grip: an Enemy Unit within 12 inches counts as Activated this Phase" {
    try expectEqual(null, try grip(1200));
    try expectEqual(.target_out_of_range, try grip(1201));
}

test "Crushing Grip: refused for a friendly Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const roach = try s.put(0, .roach, .{ .at = &.{at(1500, 1000)} });
    try beginTurn(&s, .movement, .roach_warren);
    const target: []const engine.Target = &.{.{ .unit = roach }};
    const refused = try refusedBy(&s, .{
        .unit = kerrigan,
        .ability = .crushing_grip,
        .targets = target,
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, refused);
}

/// Player 0's Marine attacks player 1's `hurt`; a Queen's Base is `gap` from the target's.
const HurtNearQueen = struct {
    s: GameScenario,
    marine: engine.UnitId,
    hurt: engine.UnitId,
    queen: engine.UnitId,

    fn init(hurt: data.UnitProfileId, gap: i32) !HurtNearQueen {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
        const target = try s.put(1, hurt, .{ .at = &.{at(1600, 1000)} });
        const y = 1000 + gap + radius(hurt) + radius(.queen);
        const queen = try s.put(1, .queen, .{ .at = &.{at(1600, y)} });
        try s.deal(1, &.{.{ .card = .{ .faction = .zerg_swarm } }});
        try s.activation(.assault, 0);
        return .{ .s = s, .marine = marine, .hurt = target, .queen = queen };
    }

    /// Every Attack Die hits and every other die fails. Returns the open window, if any.
    fn attack(w: *HurtNearQueen, target: engine.UnitId) !?engine.Decision.ReactionWindow {
        const dice = data.units[@backingInt(data.UnitProfileId.marine)]
            .weapons[0].rate_of_attack.dice;
        var faces: [32]engine.Event.DieFace = @splat(1);
        @memset(faces[0..dice], 6);
        try w.s.forceDice(&faces);
        const result = try w.s.command(0, .{ .ranged_attack = .{
            .unit = w.marine,
            .weapon = 0,
            .target = target,
        } });
        try expect(result == .accepted);
        const top = w.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }
};

test "Transfusion: another friendly Biological Unit within 4 inches suffers 2 less Damage" {
    var w = try HurtNearQueen.init(.kerrigan, 400);
    defer w.s.deinit();
    const window = (try w.attack(w.hurt)).?;
    const amount = window.trigger.damage_total.amount;
    try expectEqual(1, window.player);
    const result = try w.s.command(1, .{ .react = .{
        .unit = w.queen,
        .ability = .transfusion,
        .payment = &.{0},
    } });
    try expect(result == .accepted);
    try expectEqual(amount -| 2, w.s.unitOf(w.hurt).damage);
}

test "Transfusion: not offered past 4 inches, for the Queen herself, or a non-Biological Unit" {
    var far = try HurtNearQueen.init(.kerrigan, 401);
    defer far.s.deinit();
    try expectEqual(null, try far.attack(far.hurt));

    var own = try HurtNearQueen.init(.kerrigan, 400);
    defer own.s.deinit();
    try expectEqual(null, try own.attack(own.queen));

    var machine = try HurtNearQueen.init(.goliath, 400);
    defer machine.s.deinit();
    try expectEqual(null, try machine.attack(machine.hurt));
}

/// The weapon of this name as the Unit carries it with `upgrade`.
fn carried(
    profile: data.UnitProfileId,
    upgrade: data.UpgradeId,
    name: []const u8,
) engine.rules.loadout.WeaponSlot {
    const card = &data.units[@backingInt(profile)];
    const held = engine.rules.loadout.loadout(card, &.{upgrade}, 1);
    return held.slots()[held.slotNamed(name).?];
}

fn added(slot: engine.rules.loadout.WeaponSlot) []const @TypeOf(slot.keywords_added[0]) {
    return slot.keywords_added[0..slot.keywords_added_count];
}

test "Hydriodic Bile: Acid Saliva gains Surge Type Light and S Dice D3+1" {
    const slot = carried(.roach, .hydriodic_bile, "Acid Saliva");
    try std.testing.expectEqualSlices(data.CombatTag, &.{.light}, slot.weapon.surge_tags);
    try expectEqual(.d3_plus_1, slot.weapon.surge_dice.?);
}

test "Grooved Spines: Needle Spines gains LONG RANGE (16 inches)" {
    const slot = carried(.hydralisk, .grooved_spines, "Needle Spines");
    try expectEqual(1, added(slot).len);
    try expectEqual(16, added(slot)[0].long_range_inches);
}

test "Adrenal Glands: Claws and Shredding Claws gain PRECISION (2)" {
    const claws = carried(.zergling, .adrenal_glands, "Claws");
    try expectEqual(1, added(claws).len);
    try expectEqual(2, added(claws)[0].precision);
}

test "Zerg Creep: the army adds exactly one Creep Card" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var list: engine.lists.List = .{ .faction_card = .zerg_swarm };
    const settings: engine.lists.TableSettings = .{ .scale = .standard };
    try expect(try asksForCreep(arena.allocator(), list, settings));
    list.creep_card = .accelerating_creep;
    try expect(!try asksForCreep(arena.allocator(), list, settings));
}

fn asksForCreep(
    arena: std.mem.Allocator,
    list: engine.lists.List,
    settings: engine.lists.TableSettings,
) !bool {
    const report = try engine.lists.validate(arena, list, .current, settings);
    for (report.violations) |violation| {
        if (violation.rule == .creep_card_missing) return true;
    }
    return false;
}
