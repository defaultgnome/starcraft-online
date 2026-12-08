//! Abilities the Marauder Unit prints, upgrades included: add one here.
//! Its variants are here too: Spec Ops Marauder.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const data = @import("data");
const missions = @import("../../missions.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const shared = @import("shared.zig");
const isOwnEffect = shared.isOwnEffect;
const leave = shared.leave;

/// NON-LETHAL DAMAGE (X) of Stimpack.
const stimpack_damage = 2;

/// BUFF Speed (X) of both Stimpacks.
const stimpack_speed = 3;

/// PIERCE Armoured (X) of Magrail Munitions.
const magrail_damage = 3;

/// How near the charged friend must be for Concussive and Suppression Shells, in 1/100 inch.
const shells_distance = 800;

/// DEBUFF Speed, in inches.
const concussive_shells_debuff = 2;

const suppression_shells_debuff = 3;

pub const commando_stimpack: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = remember,
    .answer = stimpackAnswer,
};
pub const concussive_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_declared},
    .eligible = shellsEligible,
    .resolve = concussiveShellsResolve,
};
pub const kinetic_foam: Ability = .{ .kind = .passive };
pub const laser_targeting_systems: Ability = .{ .kind = .passive };
pub const magrail_munitions: Ability = .{ .kind = .passive, .answer = magrailAnswer };
pub const spec_ops_armour: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = spectreResolve,
};
pub const stimpack: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = stimpackResolve,
    .answer = stimpackAnswer,
};
pub const suppression_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_declared},
    .eligible = shellsEligible,
    .resolve = suppressionShellsResolve,
};
pub const veteran_of_tarsonis: Ability = .{ .kind = .passive, .answer = veteranOfTarsonisAnswer };

/// Leaves an Effect on the acting Unit whose meaning is the ability's `answer`.
fn remember(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try leave(ctx, use, use.acting_unit.?);
}

fn stimpackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.nonLethalDamage(use.acting_unit.?, stimpack_damage);
    try remember(ctx, use);
}

const Stimmed = struct { weapon: data.WeaponId, precision: u8 };

/// The Ranged Weapon and PRECISION (X) each card with a Stimpack prints.
fn stimmed(profile: data.UnitProfileId) Stimmed {
    return switch (profile) {
        .marine, .raynors_raider => .{ .weapon = .c_14_rifle, .precision = 3 },
        .marauder, .spec_ops_marauder => .{ .weapon = .quad_k12, .precision = 2 },
        // No other card prints one.
        else => unreachable,
    };
}

fn stimpackAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (!isOwnEffect(holder)) return;
    const carrier = holder.carrier() orelse return;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(stimpack_speed),
        .weapon => |*asked| {
            if (asked.attacker != carrier) return;
            const gained = stimmed(reader.unit(carrier).profile);
            const named = asked.id == gained.weapon;
            if (!named and asked.phase != .combat) return;
            asked.addKeyword(.{ .precision = gained.precision });
        },
        else => {},
    }
}

/// The attacker's `end_of_game` Effect says the first Attack has been made.
fn magrailAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const bearer = holder.ownerUnit() orelse return;
    if (question.* != .weapon or question.weapon.attacker != bearer) return;
    if (question.weapon.id != .quad_k12) return;
    if (reader.findEffect(bearer, .magrail_munitions) != null) return;
    question.weapon.addKeywordOnce(
        .{ .pierce = .{ .tag = .armoured, .damage = magrail_damage } },
        .{ .source = .magrail_munitions, .lasts = .end_of_game },
    );
}

/// HIDDEN until the Unit performs another action (R-100).
fn spectreResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .status_grant = .hidden },
        .expires = .until_action,
    });
}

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

fn concussiveShellsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try slowCharger(ctx, use, concussive_shells_debuff);
}

fn suppressionShellsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try slowCharger(ctx, use, suppression_shells_debuff);
}

fn slowCharger(ctx: *Ctx, use: abilities.Use, inches: u8) Ctx.Error!void {
    try ctx.addEffect(use.trigger.?.charge_declared.unit, .{
        .source = use.ability,
        .from_unit = use.owner.unit,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = inches } },
    });
}

fn veteranOfTarsonisAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const marauders = holder.ownerUnit() orelse return;
    if (question.* != .armour) return;
    const board = reader.loadBoard();
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield) continue;
        if (!missions.nearMarker(board, marauders, marker.position)) continue;
        return question.armour.addModifier(1);
    }
}
