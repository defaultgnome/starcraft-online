//! Game tests: what abilities change about a weapon.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const characteristics = engine.characteristics;
const Question = characteristics.Question;
const Holder = engine.abilities.Holder;
const Reader = engine.Reader;
const Point = engine.geometry.Point;
const targeting = engine.targeting;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const c14 = 0;
const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

/// Stand-ins for abilities not yet written, each answering as its card reads.
fn standIns(id: data.AbilityId) engine.abilities.Ability {
    return switch (id) {
        .aftershock_rounds => .{ .kind = .passive, .answer = aftershock },
        .titan_killers => .{ .kind = .passive, .answer = titanKillers },
        .target_lock => .{ .kind = .active, .answer = targetLock },
        .lurking => .{ .kind = .active, .answer = noLongRange },
        .indomitable => .{ .kind = .passive, .answer = indomitable },
        .point_blank => .{ .kind = .passive, .answer = pointBlank },
        .bombard => .{ .kind = .active, .answer = bombard },
        .coordinated_strike => .{ .kind = .active, .answer = spotting },
        else => engine.abilities.ability(id),
    };
}

fn aftershock(reader: *const Reader, _: Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const target = question.weapon.target orelse return;
    question.weapon.damage_fixed = @max(1, characteristics.size(reader, target));
}

fn titanKillers(reader: *const Reader, _: Holder, question: *Question) void {
    if (question.* != .weapon or question.weapon.phase != .combat) return;
    const target = question.weapon.target orelse return;
    if (characteristics.size(reader, target) >= 3) question.weapon.damage_fixed = 2;
}

/// The Effect sits on the enemy it was aimed at.
fn targetLock(_: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .weapon or question.weapon.target != holder.effect.unit) return;
    question.weapon.surge_tags_added.insert(.light);
    question.weapon.surge_dice = .d3_plus_1;
}

fn noLongRange(_: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .weapon or question.weapon.attacker != holder.effect.unit) return;
    question.weapon.long_range_denied = true;
}

fn indomitable(_: *const Reader, _: Holder, question: *Question) void {
    if (question.* == .may_target) question.may_target.allowed = true;
}

fn pointBlank(reader: *const Reader, _: Holder, question: *Question) void {
    if (question.* != .may_target) return;
    const rule = &question.may_target;
    if (!reader.hasStatus(rule.attacker, .siege_mode)) return;
    if (reader.engaged(rule.attacker)) rule.forbidden = true;
}

fn bombard(_: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .range_origin) return;
    const origin = &question.range_origin;
    if (origin.attacker != holder.effect.unit) return;
    origin.allowTokenSpotter(@intCast(holder.effect.effect.kind.ability_defined[0]), 300);
    origin.line_of_sight_waived = true;
    origin.ignores_hidden = true;
}

/// The Effect's carrier spots for the Unit it names.
fn spotting(_: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .range_origin) return;
    if (question.range_origin.attacker != holder.effect.effect.kind.ability_defined[0]) return;
    question.range_origin.allowSpotter(holder.effect.unit, 800);
}

fn stats(
    s: *GameScenario,
    attacker: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !characteristics.WeaponStats {
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, attacker);
    const slot = &carried.weapons[weapon];
    return characteristics.weaponWith(standIns, &reader, attacker, slot, target);
}

fn effectOn(
    s: *GameScenario,
    unit: engine.UnitId,
    source: data.AbilityId,
    kind: engine.Effect.Kind,
) !void {
    const added: engine.Effect = .{ .source = source, .kind = kind };
    try s.apply(.{ .effect_added = .{ .unit = unit, .effect = added } });
}

test "Aftershock Rounds: Damage is the target's Size, at least 1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)});
    const marauder = try put(&s, 1, .marauder, &.{at(1800, 1000)});
    const burrowed = try put(&s, 1, .roach, &.{at(1800, 1500)});
    try s.apply(.{ .status_changed = .{ .unit = burrowed, .status = .burrowed, .on = true } });
    try expectEqual(2, (try stats(&s, tank, 0, marauder)).damagePerDie(1, &.{}));
    try expectEqual(1, (try stats(&s, tank, 0, burrowed)).damagePerDie(1, &.{}));
    const sieged = try put(&s, 1, .siege_tank, &.{at(1800, 2000)});
    try s.apply(.{ .status_changed = .{ .unit = sieged, .status = .siege_mode, .on = true } });
    try expectEqual(3, (try stats(&s, tank, 0, sieged)).damagePerDie(1, &.{}));
}

test "a maximum Damage holds after a fixed one" {
    var held: characteristics.WeaponStats = .{
        .rate_of_attack = 1,
        .hit = 4,
        .hit_unclamped = 4,
        .damage = 3,
        .keywords = &.{},
        .damage_fixed = 4,
    };
    try expectEqual(4, held.damagePerDie(3, &.{}));
    held.damage_max = 1;
    try expectEqual(1, held.damagePerDie(3, &.{}));
}

test "Titan Killers changes Close Combat Damage only" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const praetor = try put(&s, 0, .praetor_guard, &.{at(1000, 1000)});
    const tank = try put(&s, 1, .siege_tank, &.{at(1800, 1000)});
    // Size 3.
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, praetor);
    for (carried.slots(), 0..) |slot, index| {
        const found = try stats(&s, praetor, @intCast(index), tank);
        const expected: ?u8 = if (slot.weapon.phase == .combat) 2 else null;
        try expectEqual(expected, found.damage_fixed);
    }
}

test "Target Lock on the target adds a Surge Type and replaces the S Dice" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const target = try put(&s, 1, .zergling, &.{at(1800, 1000)});
    try expect((try stats(&s, marine, 0, target)).surge_dice != .d3_plus_1);
    try effectOn(&s, target, .target_lock, .{ .ability_defined = .{ 0, 0 } });
    const locked = try stats(&s, marine, 0, target);
    try expectEqual(.d3_plus_1, locked.surge_dice.?);
    try expect(std.mem.findScalar(data.CombatTag, locked.surge_tags, .light) != null);
}

test "BUFF and DEBUFF on weapons apply to the named weapon and Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try put(&s, 0, .marauder, &.{at(1000, 1000)});
    const target = try put(&s, 1, .zergling, &.{at(1800, 1000)});
    const printed = try stats(&s, marauder, 0, target);
    try effectOn(&s, marauder, .resonating_glaives, .{ .weapon_buff = .{
        .weapon = "Quad K12",
        .change = .{ .characteristic = .rate_of_attack, .amount = 1 },
    } });
    try effectOn(&s, marauder, .optical_flare, .{ .weapon_debuff = .{
        .weapon = null,
        .phase = .assault,
        .change = .{ .characteristic = .range, .amount = 4 },
    } });
    const changed = try stats(&s, marauder, 0, target);
    try expectEqual(printed.rate_of_attack + 1, changed.rate_of_attack);
    try expectEqual(printed.range.? - 4, changed.range.?);
    try expectEqual(null, (try stats(&s, marauder, 1, target)).range);
}

test "a keyword granted to Close Combat Weapons is not on Ranged ones" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const target = try put(&s, 1, .zergling, &.{at(1800, 1000)});
    try effectOn(&s, marine, .stimpack, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .{ .precision = 3 },
    } });
    const rifle = try stats(&s, marine, 0, target);
    const strike = try stats(&s, marine, 1, target);
    try expect(!hasKeyword(rifle, .precision));
    try expect(hasKeyword(strike, .precision));
}

fn hasKeyword(
    found: characteristics.WeaponStats,
    kind: std.meta.Tag(@FieldType(engine.Effect.KeywordGrant, "keyword")),
) bool {
    for (found.keywords) |keyword| {
        if (keyword == kind) return true;
    }
    return false;
}

fn aimed(
    s: *GameScenario,
    attacker: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !targeting.Result {
    const reader = s.reader();
    return targeting.aimAs(standIns, &reader, attacker, weapon, target, null, .{});
}

fn refusal(result: targeting.Result) ?engine.Rejection {
    return switch (result) {
        .refused => |why| why,
        .aimed => null,
    };
}

/// The centre distance at which two Marine-sized Bases are `inches` apart.
fn apart(s: *GameScenario, unit: engine.UnitId, inches: u8) i32 {
    const radius = s.state.public.findUnit(unit).?.models[0].base.circle.radius;
    return @as(i32, inches) * 100 + 2 * @as(i32, radius);
}

test "Optical Flare: DEBUFF Range (4) shortens the reach and LONG RANGE is ignored" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(500, 1000)});
    const target = try put(&s, 1, .marine, &.{at(1000, 1000)});
    const printed = (try stats(&s, marine, c14, target)).range.?;
    try s.place(target, &.{at(500 + apart(&s, marine, printed - 4), 1000)});
    try effectOn(&s, marine, .optical_flare, .{ .weapon_debuff = .{
        .weapon = null,
        .phase = .assault,
        .change = .{ .characteristic = .range, .amount = 4 },
    } });
    try expectEqual(null, refusal(try aimed(&s, marine, c14, target)));
    try s.place(target, &.{at(501 + apart(&s, marine, printed - 4), 1000)});
    try expectEqual(.target_out_of_range, refusal(try aimed(&s, marine, c14, target)));
    try effectOn(&s, marine, .stimpack, .{ .weapon_keyword = .{
        .weapon = null,
        .keyword = .{ .long_range_inches = printed + 4 },
    } });
    try expectEqual(null, refusal(try aimed(&s, marine, c14, target)));
    try effectOn(&s, marine, .lurking, .{ .ability_defined = .{ 0, 0 } });
    try expectEqual(.target_out_of_range, refusal(try aimed(&s, marine, c14, target)));
}

test "Point Blank refuses an engaged target even where Indomitable allows it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{at(1200, 1000)});
    try expect(s.reader().engaged(tank));
    try expectEqual(null, refusal(try aimed(&s, tank, c14, enemy)));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    // The Shock Cannon: only a legal target gets as far as the missing template.
    try expectEqual(.target_illegal, refusal(try aimed(&s, tank, 1, enemy)));
}

test "Bombard: a target within 3 inches of the token, unseen, out of Range and HIDDEN" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(300, 1000)});
    const target = try put(&s, 1, .marine, &.{at(3500, 1000)});
    try s.apply(.{ .status_changed = .{ .unit = target, .status = .hidden, .on = true } });
    try s.apply(.{ .token_added = .{
        .id = 7,
        .kind = .bile_bomb,
        .owner = 0,
        .from_unit = marine,
        .circle = .{ .centre = at(3500, 1400), .radius = 50 },
    } });
    try expect(refusal(try aimed(&s, marine, c14, target)) != null);
    try effectOn(&s, marine, .bombard, .{ .ability_defined = .{ 7, 0 } });
    const result = try aimed(&s, marine, c14, target);
    try expectEqual(1, result.aimed.acting_models.len);
    try expect(result.aimed.casualtyRule() == .any);
    try s.place(target, &.{at(3500, 2400)});
    try expect(refusal(try aimed(&s, marine, c14, target)) != null);
}

test "validTargets lists a target only a spotter reaches, and names the spotter" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(300, 1000)});
    const spotter = try put(&s, 0, .marine, &.{at(3300, 1000)});
    const target = try put(&s, 1, .marine, &.{at(3600, 1000)});
    const arena = s.arena.allocator();
    const view = &s.state.public;
    const before = try targeting.validTargetsWith(standIns, arena, view, marine, c14);
    try expectEqual(0, before.len);
    try effectOn(&s, spotter, .coordinated_strike, .{ .ability_defined = .{ marine, 0 } });
    const found = try targeting.validTargetsWith(standIns, arena, view, marine, c14);
    try expectEqual(1, found.len);
    try expectEqual(target, found[0].unit);
    try expectEqual(spotter, found[0].spotter.?.unit);
}

test "R-099 a first-weapon keyword goes with the first Batch, hit or miss" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const squad = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(squad, &.{ at(1000, 1000), at(1000, 1150) });
    const target = try put(&s, 1, .marauder, &.{at(1700, 1000)});
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try effectOn(&s, squad, .infantry_weapons, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .assault,
        .keyword = .{ .critical_hit = 1 },
        .first_only = true,
    } });
    // Every die misses.
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1, 1, 1 });
    const first = try s.command(0, .{ .ranged_attack = .{
        .unit = squad,
        .weapon = c14,
        .target = target,
    } });
    var removed = false;
    for (first.accepted) |event| {
        if (event == .effect_removed) removed = true;
    }
    try expect(removed);
    try expectEqual(0, s.state.public.findUnit(squad).?.effects.len);
    try expect(!hasKeyword(try stats(&s, squad, 2, target), .critical_hit));
}

fn bileBomb(s: *GameScenario, attacker: engine.UnitId, centre: Point) !void {
    try s.apply(.{ .token_added = .{
        .id = 7,
        .kind = .bile_bomb,
        .owner = 0,
        .from_unit = attacker,
        .circle = .{ .centre = centre, .radius = 50 },
    } });
    try effectOn(s, attacker, .bombard, .{ .ability_defined = .{ 7, 0 } });
}

test "Bombard needs no Line of Sight past blocking terrain" {
    const wall: []const Point = &.{
        at(1130, 500), at(1170, 500), at(1170, 1500), at(1130, 1500),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(800, 1000)});
    const target = try put(&s, 1, .marine, &.{at(1500, 1000)});
    try expectEqual(.target_not_visible, refusal(try aimed(&s, marine, c14, target)));
    try bileBomb(&s, marine, at(1500, 1200));
    try expect((try aimed(&s, marine, c14, target)).aimed.casualtyRule() == .any);
}

test "Bombard frees casualties of a target already in Range and sight" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(800, 1000)});
    const target = try put(&s, 1, .marine, &.{at(1500, 1000)});
    try expect((try aimed(&s, marine, c14, target)).aimed.casualtyRule() == .visible_to);
    try bileBomb(&s, marine, at(1500, 1200));
    try expect((try aimed(&s, marine, c14, target)).aimed.casualtyRule() == .any);
}

fn hitDice(s: *GameScenario, unit: engine.UnitId, target: engine.UnitId) !usize {
    const result = try s.command(0, .{ .ranged_attack = .{
        .unit = unit,
        .weapon = c14,
        .target = target,
    } });
    var rolled: usize = 0;
    for (result.accepted) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != .hit) continue;
        rolled += event.dice_rolled.results.len;
    }
    return rolled;
}

test "R-099 a first-weapon BUFF is in the dice of the Batch that spends it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const target = try put(&s, 1, .marauder, &.{at(1700, 1000)});
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const printed = (try stats(&s, marine, c14, target)).rate_of_attack;
    try effectOn(&s, marine, .resonating_glaives, .{ .weapon_buff = .{
        .weapon = null,
        .change = .{ .characteristic = .rate_of_attack, .amount = 2 },
        .first_only = true,
    } });
    try expectEqual(@as(usize, printed) + 2, try hitDice(&s, marine, target));
    try expectEqual(0, s.state.public.findUnit(marine).?.effects.len);
}
