//! Abilities that cards of more than one Faction name, one declaration per `AbilityId`.

const abilities = @import("../abilities.zig");
const ids = @import("../ids.zig");
const Ability = abilities.Ability;
const Ctx = @import("ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;
const Question = @import("../rules/question.zig").Question;
const Reader = @import("reader.zig").Reader;

/// Added to the Unit's Supply.
const commander_supply_bonus = 1;
/// In 1/100 inch.
const detection_distance = 600;
/// In 1/100 inch.
const restoration_distance = 400;
/// Horizontal, in 1/100 inch.
const squadron_coherency_distance = 400;

pub const commander: Ability = .{ .kind = .passive, .answer = commanderAnswer };
pub const detection: Ability = .{ .kind = .passive, .aura = true, .answer = detectionAnswer };
/// IMPACT (X) Y: the Charge resolves it (`impact.zig`), reading X and Y from this text.
pub const devastating_charge: Ability = .{ .kind = .passive };
/// An aura: the Evade Roll it grants belongs to the Unit its own Unit shoots.
pub const indomitable: Ability = .{ .kind = .passive, .aura = true, .answer = indomitableAnswer };
pub const restoration: Ability = .{
    .kind = .reaction,
    .triggers = &.{.debuff_received},
    .eligible = restorationEligible,
    .resolve = restorationResolve,
};
pub const squadron: Ability = .{ .kind = .passive, .answer = squadronAnswer };
/// D15: its rules are the callers of `Reader.isStructure`.
pub const structure: Ability = .{ .kind = .passive };

fn commanderAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const unit = holder.ownerUnit() orelse return;
    const asked = switch (question.*) {
        .objective_supply => |*asked| asked,
        .disengage_supply => |*asked| asked,
        else => return,
    };
    if (asked.unit == unit) asked.bonus +|= commander_supply_bonus;
}

fn detectionAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    detectionWithin(reader, holder, question, detection_distance);
}

/// "While Enemy Units are Within X of this Unit, they lose HIDDEN": Detection's 6" and the
/// Infested Missile Turret's 8".
pub fn detectionWithin(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
    distance: i32,
) void {
    // An aura returns on other questions before it asks the Reader anything.
    if (question.* != .detection) return;
    const source = holder.ownerUnit() orelse return;
    if (reader.setThisRound(source)) return;
    const unit = question.detection.unit;
    if (!reader.isEnemy(source, unit)) return;
    if (!reader.unitWithin(source, unit, distance)) return;
    question.detection.detected = true;
}

/// FAQ: only an Unengaged Unit on the other side, never one in a different engagement.
fn indomitableAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    // An aura returns on other questions before it asks the Reader anything.
    switch (question.*) {
        .may_target => |*rule| {
            const unit = holder.ownerUnit() orelse return;
            const other = if (unit == rule.attacker)
                rule.target
            else if (unit == rule.target) rule.attacker else return;
            if (reader.engaged(unit) and !reader.engaged(other)) rule.allowed = true;
        },
        // The defender of a shot out of combat. One shot into combat is Engaged, which
        // grants the Roll by itself.
        .evade_granted => |*grant| {
            const unit = holder.ownerUnit() orelse return;
            if (grant.attacker != unit or grant.attack_kind != .ranged) return;
            if (reader.engaged(unit) and !reader.engaged(grant.defender)) grant.granted = true;
        },
        else => {},
    }
}

/// A friendly Unit Within 4" that this Unit sees (R-138) has just received a DEBUFF.
fn restorationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const healer = occasion.owner.unitOrNull() orelse return false;
    const debuffed = occasion.trigger.debuff_received.unit;
    if (reader.isEnemy(healer, debuffed)) return false;
    if (!reader.unitWithin(healer, debuffed, restoration_distance)) return false;
    // R-138
    return reader.unitVisible(healer, debuffed);
}

fn restorationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const debuffed = use.trigger.?.debuff_received.unit;
    // Removals replace the slice, so this one stays as it was while it is walked.
    for (ctx.reader.unit(debuffed).effects) |held| switch (held.kind) {
        .debuff, .weapon_debuff => try removeDebuff(ctx, debuffed, held),
        else => {},
    };
    // INFESTATION is "treated as a DEBUFF", so the one that was just received goes too.
    switch (use.trigger.?.debuff_received.source) {
        .spread_infestation, .infestation_jump, .parasitic_bio_toxins => {
            try ctx.removeStatus(debuffed, .infestation);
        },
        else => {},
    }
}

/// Only the DEBUFF goes. Optical Flare also denies LONG RANGE, so its Effect stays without one.
fn removeDebuff(ctx: *Ctx, unit: ids.UnitId, held: Effect) Ctx.Error!void {
    if (held.source != .optical_flare) return ctx.removeEffect(unit, held.source);
    var rest = held;
    rest.kind = .{ .ability_defined = .{ 0, 0 } };
    // The same source replaces (R-047).
    try ctx.addEffect(unit, rest);
}

fn squadronAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const unit = holder.ownerUnit() orelse return;
    if (question.* != .coherency or question.coherency.unit != unit) return;
    question.coherency.distance = squadron_coherency_distance;
}
