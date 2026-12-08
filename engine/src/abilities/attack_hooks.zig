//! What an ability changes about one attack, and Damage dealt outside one.

const std = @import("std");
const abilities = @import("../abilities.zig");
const dice = @import("../dice.zig");
const evade = @import("../attack/evade.zig");
const hits_queue = @import("hits.zig");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// Changes that last as long as the attack waiting on a Reaction.
pub const AttackModifiers = sequence.Modifiers;

/// Onto the attack waiting on this Reaction, read when its stage comes; nothing when no attack
/// waits. TOUGH, DODGE, Evade and Damage go to the pool being resolved: before the roll to hit,
/// that of the target the `attack_declared` being answered names, else the primary target's.
pub fn attackModifiers(ctx: *Ctx, modifiers: AttackModifiers) Exec.Error!void {
    if (sequence.waitingStage(ctx.exec) == null) return;
    try sequence.addModifiers(ctx.exec, modifiers, declaredTarget(ctx));
}

/// To the attack waiting on this Reaction, in the pool `attackModifiers` would change; nothing
/// when none has yet to roll.
pub fn addAttackDice(ctx: *Ctx, amount: i8) Exec.Error!void {
    if (sequence.waitingStage(ctx.exec) != .hit) return;
    try sequence.addAttackDice(ctx.exec, amount, declaredTarget(ctx));
}

/// Only at `attack_declared`: the new target must be one the weapon could have been aimed at.
pub fn redirectAttack(ctx: *Ctx, unit: ids.UnitId) Ctx.Error!void {
    if (try sequence.redirect(ctx.exec, unit)) |why| return ctx.refuse(why);
}

/// R-108: Damage outside an attack, queued as HITS are, with no Armour or Evade Roll. It is
/// removed by casualty rule `.any`; Shield rules and `damage_total` Reactions apply.
pub fn damage(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
    if (amount == 0) return;
    // Hard limit: no ability deals this much at once.
    std.debug.assert(amount <= std.math.maxInt(u8));
    const target = ctx.exec.view().findUnit(unit) orelse return;
    if (!target.onBattlefield()) return;
    try hits_queue.queue(ctx.exec, ctx.resolving_floor, .{
        .source = sourceUnit(ctx),
        .ability = ctx.ability,
        .target = unit,
        .count = @intCast(amount),
        .damage = 1,
        .direct = true,
    });
}

pub fn nonLethalDamageFrom(
    ctx: *Ctx,
    source: ?ids.UnitId,
    unit: ids.UnitId,
    amount: u16,
) Exec.Error!void {
    return nonLethalDamageFromWith(abilities.ability, ctx, source, unit, amount);
}

/// R-107: against an enemy's NON-LETHAL DAMAGE a Unit granted Evade rolls one die per point,
/// and each success removes one. `lookup` answers the questions, so tests can supply their own.
pub fn nonLethalDamageFromWith(
    comptime lookup: abilities.Lookup,
    ctx: *Ctx,
    source: ?ids.UnitId,
    unit: ids.UnitId,
    amount: u16,
) Exec.Error!void {
    const saved = try evaded(lookup, ctx, source, unit, amount);
    try ctx.nonLethalDamage(unit, amount - saved);
}

fn evaded(
    comptime lookup: abilities.Lookup,
    ctx: *Ctx,
    source: ?ids.UnitId,
    unit: ids.UnitId,
    amount: u16,
) Exec.Error!u16 {
    const from = source orelse return 0;
    if (amount == 0 or !ctx.reader.isEnemy(from, unit)) return 0;
    const attack: evade.Attack = .{ .attacker = from, .target = unit, .kind = .ability };
    if (!evade.grantedWith(lookup, &ctx.reader, attack)) return 0;
    const roll: evade.Roll = .{ .defender = unit, .attacker = from, .kind = .ability };
    const target_number = evade.targetNumberWith(lookup, &ctx.reader, roll) orelse return 0;
    const count: u8 = @intCast(@min(amount, std.math.maxInt(u8)));
    const player = ctx.reader.owner(unit);
    const faces = try ctx.exec.rollD6(count, player, .evade, @intCast(target_number));
    var saved: u16 = 0;
    for (faces) |face| {
        if (dice.passes(face, target_number)) saved += 1;
    }
    return saved;
}

/// As `Ctx` names the Unit behind HITS: the Activated Unit, else the one whose ability it is.
fn sourceUnit(ctx: *const Ctx) ?ids.UnitId {
    const use = ctx.use orelse return null;
    if (use.acting_unit) |unit| return unit;
    return switch (use.owner) {
        .unit => |unit| unit,
        .card => null,
    };
}

fn declaredTarget(ctx: *const Ctx) ?ids.UnitId {
    const use = ctx.use orelse return null;
    const trigger = use.trigger orelse return null;
    return if (trigger == .attack_declared) trigger.attack_declared.target else null;
}

test {
    _ = @import("attack_hooks_test.zig");
}
