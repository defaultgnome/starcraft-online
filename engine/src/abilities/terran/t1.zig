//! Terran abilities, batch T1, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const activation = @import("../../flow/activation.zig");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const ids = @import("../../ids.zig");
const missions = @import("../../missions.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// How near the spotter a target must be for Coordinated Strike, in 1/100 inch.
const coordinated_strike_distance = 800;
/// How near the charged friend must be for Concussive and Suppression Shells, in 1/100 inch.
const shells_distance = 800;
/// DEBUFF Speed, in inches.
const concussive_shells_debuff = 2;
const suppression_shells_debuff = 3;
/// In 1/100 inch.
const anti_armour_missile_range = 1200;
const field_repair_heal = 2;
/// In 1/100 inch.
const go_go_go_distance = 200;
/// How near Medics must be for Medpack and Life Support, in 1/100 inch.
const medic_distance = 400;
/// In 1/100 inch.
const slugthrower_distance = 800;
/// BUFF Speed (2) and PRECISION (2).
const super_stimpack_value = 2;

/// Optical Flare reads it for its Range.
pub const a_13_flash_grenade_launcher: Ability = .{ .kind = .passive };
pub const advanced_medic_facilities: Ability = .{ .kind = .passive };
pub const anti_armour_missile: Ability = .{
    .kind = .active,
    .check = antiArmourMissileCheck,
    .resolve = antiArmourMissileResolve,
};
pub const ares_class_targeting_system: Ability = .{ .kind = .passive };
pub const battle_preparation: Ability = .{ .kind = .passive };
pub const concussive_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_declared},
    .eligible = shellsEligible,
    .resolve = concussiveShellsResolve,
};
pub const coordinated_strike: Ability = .{
    .kind = .active,
    .check = coordinatedStrikeCheck,
    .resolve = coordinatedStrikeResolve,
    .answer = coordinatedStrikeAnswer,
};
pub const field_repair: Ability = .{
    .kind = .active,
    .check = fieldRepairCheck,
    .resolve = fieldRepairResolve,
};
pub const go_go_go: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .gate = goGoGoGate,
    .check = goGoGoCheck,
    .resolve = goGoGoResolve,
};
pub const heavy_plating: Ability = .{ .kind = .passive, .answer = heavyPlatingAnswer };
pub const kinetic_foam: Ability = .{ .kind = .passive };
pub const laser_targeting_systems: Ability = .{ .kind = .passive };
pub const life_support: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = lifeSupportEligible,
    .resolve = lifeSupportResolve,
};
pub const medpack: Ability = .{ .kind = .active, .check = medpackCheck, .resolve = medpackResolve };
pub const mode_transformation: Ability = .{
    .kind = .active,
    .check = noTargetsCheck,
    .resolve = modeTransformationResolve,
};
pub const slugthrower: Ability = .{ .kind = .passive, .answer = slugthrowerAnswer };
/// Medpack and Life Support read it.
pub const stabilizer_medpacks: Ability = .{ .kind = .passive };
pub const super_stimpack: Ability = .{
    .kind = .active,
    .check = noTargetsCheck,
    .resolve = superStimpackResolve,
    .answer = superStimpackAnswer,
};
pub const suppression_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_declared},
    .eligible = shellsEligible,
    .resolve = suppressionShellsResolve,
};
pub const terran_tenacity: Ability = .{
    .kind = .active,
    .check = terranTenacityCheck,
    .resolve = terranTenacityResolve,
};
pub const veteran_of_tarsonis: Ability = .{ .kind = .passive, .answer = veteranOfTarsonisAnswer };

/// An enemy charges the Marauders, or a friend Within 8" that they see (FAQ). Concussive and
/// Suppression Shells both ask this.
fn shellsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const marauders = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const charge = occasion.trigger.charge_declared;
    if (!reader.isEnemy(marauders, charge.unit)) return false;
    for (charge.targets) |target| {
        if (target == marauders) return true;
        if (reader.isEnemy(marauders, target)) continue;
        if (!reader.unitWithin(marauders, target, shells_distance)) continue;
        if (reader.unitVisible(marauders, target)) return true;
    }
    return false;
}

fn concussiveShellsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try slowCharger(ctx, use, concussive_shells_debuff);
}

fn suppressionShellsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try slowCharger(ctx, use, suppression_shells_debuff);
}

fn slowCharger(ctx: *Ctx, use: abilities.Use, inches: u8) Exec.Error!void {
    try ctx.addEffect(use.trigger.?.charge_declared.unit, .{
        .source = use.ability,
        .from_unit = use.owner.unit,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = inches } },
    });
}

/// A friendly Unit, not Engaged now (R-057); no range or Line of Sight.
fn coordinatedStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (reader.owner(friend) != use.player) return .target_illegal;
    if (!reader.onBattlefield(friend) or reader.engaged(friend)) return .target_illegal;
    return null;
}

fn coordinatedStrikeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .coordinated_strike,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// The Unit carrying the Effect spots for the Shock Cannon of the tank that made it.
fn coordinatedStrikeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    const origin = switch (question.*) {
        .range_origin => |*origin| origin,
        else => return,
    };
    if (origin.attacker != held.effect.from_unit) return;
    if (!std.mem.eql(u8, origin.weapon_name, "Shock Cannon")) return;
    origin.allowSpotter(held.unit, coordinated_strike_distance);
}

fn antiArmourMissileCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player) return .target_illegal;
    return reader.targetRefusal(use.owner, enemy, anti_armour_missile_range, .{});
}

fn antiArmourMissileResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .anti_armour_missile,
        .from_unit = use.acting_unit,
        .kind = .{ .debuff = .{ .characteristic = .armour, .amount = 1 } },
    });
}

fn noTargetsCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

/// The Move itself is judged as it is made: a refused one refuses the command.
fn goGoGoCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (goGoGoGate(reader, use)) |why| return why;
    if (use.path == null) return .end_illegal;
    return noTargetsCheck(reader, use);
}

fn goGoGoGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.hasTag(use.acting_unit.?, .biological)) null else .target_illegal;
}

fn goGoGoResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try activation.extraMove(ctx, use.acting_unit.?, use.path.?, go_go_go_distance);
}

fn fieldRepairCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .mechanical)) return .target_illegal;
    return noTargetsCheck(reader, use);
}

fn fieldRepairResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.heal(use.acting_unit.?, field_repair_heal);
}

/// Another friendly Biological Unit Within 4" that the Medics see (rules 10.1).
fn medpackCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (friend == use.owner.unit or reader.owner(friend) != use.player) return .target_illegal;
    if (!reader.hasTag(friend, .biological)) return .target_illegal;
    return reader.targetRefusal(use.owner, friend, medic_distance, .{});
}

fn medpackResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const friend = use.targets[0].unit;
    try ctx.heal(friend, medicCount(&ctx.reader, use.owner.unit, friend));
}

/// Another friendly Biological Unit Within 4" that the Medics see takes Damage.
fn lifeSupportEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const medics = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const hurt = occasion.trigger.damage_total.unit;
    if (hurt == medics or reader.isEnemy(medics, hurt)) return false;
    if (!reader.hasTag(hurt, .biological)) return false;
    if (!reader.unitWithin(medics, hurt, medic_distance)) return false;
    // R-128
    return reader.unitVisible(medics, hurt);
}

/// FAQ: it comes off the Total Damage, so Damage the Unit already had can go too.
fn lifeSupportResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const hurt = use.trigger.?.damage_total.unit;
    try ctx.reducePendingDamage(medicCount(&ctx.reader, use.owner.unit, hurt));
}

/// The Medics' Models Within 4" of `friend`, and one more with Stabilizer Medpacks.
fn medicCount(reader: *const Reader, medics: ids.UnitId, friend: ids.UnitId) u8 {
    const near = reader.modelsWithin(medics, friend, medic_distance);
    const upgrades = reader.unit(medics).upgrades;
    const stabilized = std.mem.findScalar(data.UpgradeId, upgrades, .stabilizer_medpacks) != null;
    return near + @intFromBool(stabilized);
}

fn modeTransformationResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const tank = use.acting_unit.?;
    if (ctx.reader.hasStatus(tank, .siege_mode)) {
        try ctx.removeStatus(tank, .siege_mode);
    } else {
        try ctx.addStatus(tank, .siege_mode);
    }
}

/// One Effect for both halves: a second of the same source would replace the first (R-047).
fn superStimpackResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .super_stimpack,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn superStimpackAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect) return;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(super_stimpack_value),
        .weapon => |*weapon| weapon.addKeyword(.{ .precision = super_stimpack_value }),
        else => {},
    }
}

fn terranTenacityCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (reader.view.first_player_locked) return .not_eligible_now;
    return noTargetsCheck(reader, use);
}

fn terranTenacityResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.claimFirstPlayer(use.player, true);
}

fn slugthrowerAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const marines = holderUnit(holder) orelse return;
    const weapon = switch (question.*) {
        .weapon => |*weapon| weapon,
        else => return,
    };
    if (!std.mem.eql(u8, weapon.name, "C-14 Rifle")) return;
    const target = weapon.target orelse return;
    if (!reader.unitWithin(marines, target, slugthrower_distance)) return;
    weapon.addKeyword(.{ .anti_evade = 1 });
}

fn heavyPlatingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const tank = holderUnit(holder) orelse return;
    if (question.* != .target_keywords) return;
    if (reader.hasStatus(tank, .siege_mode)) return;
    question.target_keywords.addTough(1);
}

fn veteranOfTarsonisAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const marauders = holderUnit(holder) orelse return;
    if (question.* != .armour) return;
    const board = reader.loadBoard();
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield) continue;
        if (!missions.nearMarker(board, marauders, marker.position)) continue;
        return question.armour.addModifier(1);
    }
}

/// The Unit whose passive is asked.
fn holderUnit(holder: abilities.Holder) ?ids.UnitId {
    return switch (holder) {
        .owner => |held| switch (held.owner) {
            .unit => |id| id,
            .card => null,
        },
        .effect, .token => null,
    };
}
