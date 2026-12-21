//! Abilities the Terran Summoned Unit cards print (Auto-Turret, Holo Decoy, Point Defense Drone,
//! Sabotage Drone): add one here. `todo` marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const data = @import("data");
const command = @import("../../command.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;

/// In 1/100 inch.
const hologram_distance = 400;

/// Its rules are where Structure's are: a Decoy is no target of an ability and contests no
/// Marker (`Reader`, `marker_control`), cannot Charge (`charge.zig`), and is never Engaged
/// (`engagement.modelsEngaged`, `movement_rules.nearEnemy`; R-197).
pub const decoy: Ability = .{ .kind = .passive };
/// Its rules are in the geometry (`Body.displacement`, `traverse.endpointFits`) and in
/// `displacement.zig`, as Structure's are (R-198).
pub const gliding: Ability = .{ .kind = .passive };
/// Hits no one's Unit by name, so it ignores what stops an ability's target: it reaches both
/// sides and a Structure (R-174), twice.
pub const have_a_nice_day: Ability = .{
    .kind = .passive,
    .triggers = &.{.phase_ending},
    .on = niceDayOn,
};
pub const lethal_hologram: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = hologramAnswer,
};
/// R-196: offered once an Enemy Unit's Activation has ended, before the next Unit activates.
pub const overwatch: Ability = .{
    .kind = .reaction,
    .triggers = &.{.activation_ending},
    .eligible = overwatchEligible,
    .resolve = overwatchResolve,
};
/// Not asked for an INSTANT attack: it has no declaration to answer (`ranged_attack.zig`).
pub const point_defense_laser: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_declared},
    .on = laserOn,
};
/// R-199: asked at the End of the Round, and only while the Decoy still stands, so the player
/// orders it before Timed Life (R-061).
pub const surprise: Ability = .{
    .kind = .passive,
    .triggers = &.{.round_ending},
    .eligible = surpriseEligible,
    .on = surpriseOn,
    .answer_path = .near_owner,
};
pub const timed_life: Ability = .{
    .kind = .passive,
    .triggers = &.{.round_ending},
    .on = timedLifeOn,
};

/// In 1/100 inch.
const overwatch_distance = 800;
const laser_distance = 400;
const laser_dice = 2;
const nice_day_distance = 300;

/// "When another Friendly Unit Within 4" is targeted by a Ranged Attack, remove up to 2 dice from
/// the Attack Pool. Then remove this Unit."
fn laserOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const drone = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    const target = occasion.trigger.attack_declared.target;
    if (target == drone or ctx.reader.isEnemy(drone, target)) return;
    if (!ctx.reader.unitWithin(drone, target, laser_distance)) return;
    try ctx.addAttackDice(-laser_dice);
    try ctx.removeUnit(drone);
}
const nice_day_hits = 5;

fn niceDayOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    if (occasion.trigger.phase_ending.phase != .assault) return;
    const drone = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    if (!ctx.reader.onBattlefield(drone)) return;
    for (ctx.reader.view.units) |unit| {
        if (unit.id == drone or !ctx.reader.unitWithin(drone, unit.id, nice_day_distance)) continue;
        try ctx.hits(.{ .unit = unit.id, .count = nice_day_hits, .damage = 1 });
        if (ctx.reader.isStructure(unit.id)) {
            try ctx.hits(.{ .unit = unit.id, .count = nice_day_hits, .damage = 1 });
        }
    }
}

fn surpriseEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const hologram = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    return reader.onBattlefield(hologram) and surprisedNova(reader, hologram) != null;
}

fn surpriseOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const hologram = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    // Timed Life may have removed it for good.
    if (ctx.reader.view.findUnit(hologram) == null) return;
    if (!ctx.reader.onBattlefield(hologram)) return;
    try ctx.askInput(.{ .player = occasion.player, .kind = .path }, surpriseSet);
}

fn surpriseSet(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
    if (answer.decline) return;
    const path = answer.path orelse return ctx.refuse(.end_illegal);
    const hologram = switch (waiting.owner) {
        .unit => |id| id,
        .card => return,
    };
    // Timed Life may have removed it before the answer.
    if (ctx.reader.view.findUnit(hologram) == null) return;
    const nova = surprisedNova(&ctx.reader, hologram) orelse return;
    try ctx.setInCoherency(nova, path, hologram);
}

/// R-199: the Nova on the battlefield that Surprise! sets: the Decoy's own, else the first.
pub fn surprisedNova(reader: *const Reader, hologram: ids.UnitId) ?ids.UnitId {
    const parent = reader.unit(hologram).summoned_by;
    var found: ?ids.UnitId = null;
    for (reader.view.units) |unit| {
        if (unit.owner != reader.owner(hologram) or !unit.onBattlefield()) continue;
        if (unit.profile != .nova_stealth and unit.profile != .nova_assault) continue;
        if (unit.id == parent) return unit.id;
        if (found == null) found = unit.id;
    }
    return found;
}

fn overwatchEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const turret = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const ending = occasion.trigger.activation_ending.unit;
    if (!reader.isEnemy(turret, ending) or !reader.onBattlefield(ending)) return false;
    // Full aiming waits for `resolve`: HIDDEN or Engaged edge cases refuse there.
    return reader.unitWithin(turret, ending, overwatch_distance) and
        reader.unitVisible(turret, ending);
}

fn overwatchResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const turret = switch (use.owner) {
        .unit => |id| id,
        .card => return,
    };
    const target = use.trigger.?.activation_ending.unit;
    const slot = ctx.reader.loadout(turret).slotOf(.gauss_cannon).?;
    try ctx.rangedAttack(turret, slot, target);
}

/// "Remove this Unit at the End of the Round" for each of the player's `profile` Units.
pub fn removeAll(
    ctx: *Ctx,
    player: ids.PlayerId,
    profile: data.UnitProfileId,
) Ctx.Error!void {
    for (ctx.reader.view.units) |unit| {
        if (unit.owner != player or unit.profile != profile or !unit.onBattlefield()) continue;
        try ctx.removeUnit(unit.id);
    }
}

fn timedLifeOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const unit = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    try ctx.removeUnit(unit);
}

/// "All Weapons of Friendly Units targeting an Enemy Unit Within 4" of this Unit gain
/// PRECISION (1)."
fn hologramAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .weapon) return;
    const decoy_unit = holder.ownerUnit() orelse return;
    const asked = &question.weapon;
    const target = asked.target orelse return;
    if (reader.isEnemy(decoy_unit, asked.attacker)) return;
    if (!reader.isEnemy(decoy_unit, target)) return;
    if (reader.unitWithin(decoy_unit, target, hologram_distance)) {
        asked.addKeyword(.{ .precision = 1 });
    }
}
