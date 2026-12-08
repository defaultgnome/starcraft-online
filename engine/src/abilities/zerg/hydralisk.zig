//! Abilities the Hydralisk Unit prints, upgrades included: add one here.

const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const data = @import("data");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;

// Ancillary Carapace's `ability_defined`: whether it has been used in the running Activation,
// and whether outside any in this Phase.
const used_in_activation = 0;
const used_outside = 1;

// Distances in 1/100 inch.
const lunge_reach = 1000;

pub const ancillary_carapace: Ability = .{
    .kind = .passive,
    .triggers = &.{ .armour_roll, .activation_started },
    .eligible = ancillaryEligible,
    .on = ancillaryOn,
};
pub const grooved_spines: Ability = .{ .kind = .passive };
pub const lunge: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_resolved},
    .eligible = lungeEligible,
    .resolve = lungeResolve,
};
pub const lurking: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .eligible = lurkingEligible,
    .on = lurkingOn,
    .answer = lurkingAnswer,
};

/// The Armour Roll of the Unit itself that has not had it yet (R-118), or an Activation
/// starting while the last one's use is still recorded.
fn ancillaryEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    // The marker is an Effect of this ability: only the Unit's own passive listens.
    if (occasion.effect != null) return false;
    const unit = occasion.owner.unit;
    const used = usedBy(reader, unit);
    switch (occasion.trigger) {
        .activation_started => return used[used_in_activation] != 0,
        .armour_roll => |roll| {
            if (roll.unit != unit or roll.amount == 0) return false;
            return used[slotNow(reader)] == 0;
        },
        else => unreachable,
    }
}

fn ancillaryOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const unit = occasion.owner.unit;
    var used = usedBy(&ctx.reader, unit);
    if (occasion.trigger == .activation_started) {
        used[used_in_activation] = 0;
    } else {
        used[slotNow(&ctx.reader)] = 1;
        try ctx.attackModifiers(.{ .tough = 1 });
    }
    try ctx.addEffect(unit, .{
        .source = .ancillary_carapace,
        .kind = .{ .ability_defined = used },
        .expires = .end_of_phase,
    });
}

fn usedBy(reader: *const Reader, unit: ids.UnitId) [2]u32 {
    const held = reader.findEffect(unit, .ancillary_carapace) orelse return .{ 0, 0 };
    return held.kind.ability_defined;
}

/// R-118: no player is active outside an Activation.
fn slotNow(reader: *const Reader) usize {
    return if (reader.view.active_player != null) used_in_activation else used_outside;
}

/// The marker is an Effect of this ability naming the first Unit to make a Ranged Attack on
/// this one this Round: every Batch of that attack counts as it.
fn lurkingEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.effect != null or occasion.owner != .unit) return false;
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner.unit != attack.target or reader.view.phase != .assault) return false;
    // R-146: only the first attacking Unit is recorded.
    return reader.findEffect(attack.target, .lurking) == null;
}

fn lurkingOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const attack = occasion.trigger.attack_resolved;
    try ctx.addEffect(attack.target, .{
        .source = .lurking,
        .kind = .{ .ability_defined = .{ attack.unit, 0 } },
    });
}

fn lurkingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or holder.owner.owner != .unit) return;
    const unit = holder.owner.owner.unit;
    switch (question.*) {
        .evade_granted => |*asked| {
            if (asked.defender != unit or asked.attack_kind != .ranged) return;
            if (lurks(reader, unit, asked.attacker)) asked.granted = true;
        },
        .evade_roll => |*roll| {
            if (roll.defender != unit or roll.attack_kind != .ranged) return;
            if (!lurks(reader, unit, roll.attacker) or !reader.onCreep(unit)) return;
            roll.tally.addModifier(1);
        },
        else => {},
    }
}

fn lurks(reader: *const Reader, unit: ids.UnitId, attacker: ?ids.UnitId) bool {
    if (!reader.hasStatus(unit, .stationary)) return false;
    const first = reader.findEffect(unit, .lurking) orelse return true;
    return first.kind.ability_defined[0] == (attacker orelse return false);
}

fn isRangedWeapon(reader: *const Reader, attacker: ids.UnitId, id: data.WeaponId) bool {
    const carried = reader.loadout(attacker);
    const slot = carried.slotOf(id) orelse return false;
    return carried.weapons[slot].weapon.phase == .assault;
}

/// R-142: measured once the attack has resolved.
fn lungeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const hydralisk = switch (occasion.owner) {
        .unit => |unit| unit,
        .card => return false,
    };
    const attack = occasion.trigger.attack_resolved;
    if (attack.target == hydralisk or reader.owner(attack.target) != occasion.player) return false;
    if (!reader.onBattlefield(attack.unit)) return false;
    if (!reader.unitWithin(hydralisk, attack.target, lunge_reach)) return false;
    if (!isRangedWeapon(reader, attack.unit, attack.weapon)) return false;
    return !reader.engaged(hydralisk);
}

/// R-123: a Move of its full Speed Directly Towards the attacker.
fn lungeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.owner.unit;
    const speed = characteristics.speed(&ctx.reader, unit) orelse return;
    try ctx.moveDirectly(.{
        .unit = unit,
        .target = .{ .unit = use.trigger.?.attack_resolved.unit },
        .direction = .towards,
        .distance = @as(i32, speed) * geometry.limits.units_per_inch,
    });
}
