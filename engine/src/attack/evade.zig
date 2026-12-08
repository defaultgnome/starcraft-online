//! Whether a target may make an Evade Roll against an attack (rules 8.7.4 step 4, 7.1.3,
//! Part 11), and the Target Number it rolls. However many reasons grant one, it is rolled once.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
const tallies = @import("../rules/tally.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const reader_file = @import("../abilities/reader.zig");
const unit_file = @import("../unit.zig");
const Event = @import("../event.zig").Event;
const Reader = reader_file.Reader;

const Lookup = fn (data.AbilityId) abilities.Ability;

pub const Attack = struct {
    attacker: ?ids.UnitId,
    target: ids.UnitId,
    kind: questions.AttackKind,
    indirect_fire: bool = false,
    /// Where the attack comes from (R-058).
    acting_models: []const Event.ModelRef = &.{},
};

/// One Evade Roll's changes that are not the defender's own.
pub const Roll = struct {
    defender: ids.UnitId,
    /// Null for HITS with no Unit behind them.
    attacker: ?ids.UnitId,
    /// ANTI-EVADE (X).
    anti_evade: u8 = 0,
    /// From abilities answering this attack's windows.
    modifier: i8 = 0,
    fixed: ?u8 = null,
    kind: ?questions.AttackKind = null,
};

pub fn granted(reader: *const Reader, attack: Attack) bool {
    return grantedWith(abilities.ability, reader, attack);
}

/// `granted` with the abilities' code from `lookup`, so tests can supply their own.
pub fn grantedWith(comptime lookup: Lookup, reader: *const Reader, attack: Attack) bool {
    const target = attack.target;
    // R-107: the statuses grant Evade against attacks; Damage from an ability is not one.
    if (attack.kind != .ability) {
        if (reader.hasStatus(target, .hidden)) return true;
        if (reader.hasStatus(target, .burrowed)) return true;
    }
    if (attack.kind == .ranged) {
        if (reader.engaged(target)) return true;
        if (highGroundCover(reader, attack)) return true;
        if (attack.indirect_fire and !anySees(reader, attack)) return true;
    }
    return askAbilities(lookup, reader, attack).granted;
}

/// Whether an Evade Roll is allowed against Damage dealt outside an attack.
pub fn grantedOutsideAttack(reader: *const Reader, attack: Attack) bool {
    return askAbilities(abilities.ability, reader, attack).outside_attack;
}

fn askAbilities(
    comptime lookup: Lookup,
    reader: *const Reader,
    attack: Attack,
) questions.Grant {
    var question: questions.Question = .{ .evade_granted = .{
        .defender = attack.target,
        .attacker = attack.attacker,
        .attack_kind = attack.kind,
    } };
    asking.askWith(lookup, reader, attack.target, &question);
    const grant = question.evade_granted;
    // Outside an attack is only ever asked of a granted Evade.
    if (grant.outside_attack) std.debug.assert(grant.granted);
    return grant;
}

/// Null: no Evade to roll. A fixed Target Number ignores every modifier and ANTI-EVADE; of
/// two, the better one counts.
pub fn targetNumber(reader: *const Reader, roll: Roll) ?u8 {
    return targetNumberWith(abilities.ability, reader, roll);
}

/// `targetNumber` with the abilities' code from `lookup`, so tests can supply their own.
pub fn targetNumberWith(comptime lookup: Lookup, reader: *const Reader, roll: Roll) ?u8 {
    var question: questions.Question = .{ .evade_roll = .{
        .defender = roll.defender,
        .attacker = roll.attacker,
        .attack_kind = roll.kind,
    } };
    asking.askWith(lookup, reader, roll.defender, &question);
    const asked = question.evade_roll;
    if (better(roll.fixed, asked.fixed)) |fixed| return tallies.clampTargetNumber(fixed);
    var tally = asked.tally;
    tally.addModifier(roll.modifier);
    tally.modifier -|= roll.anti_evade;
    return characteristics.evadeAgainst(reader, roll.defender, tally);
}

fn better(a: ?u8, b: ?u8) ?u8 {
    const first = a orelse return b;
    const second = b orelse return first;
    return @min(first, second);
}

/// Every target Model is on HIGH GROUND (R-038) and some acting Model is not. Flying Units
/// neither benefit nor attack from below.
fn highGroundCover(reader: *const Reader, attack: Attack) bool {
    if (reader.hasTag(attack.target, .flying)) return false;
    const board = reader.loadBoard();
    for (reader.unit(attack.target).models) |model| {
        if (!onHighGround(board, model)) return false;
    }
    for (attack.acting_models) |actor| {
        if (reader.hasTag(actor.unit, .flying)) continue;
        const models = reader.unit(actor.unit).models;
        if (actor.model >= models.len) continue;
        if (!onHighGround(board, models[actor.model])) return true;
    }
    return false;
}

fn onHighGround(board: *const geometry.Board, model: unit_file.Model) bool {
    const circle = reader_file.circleOf(model);
    return geometry.elevation.standing(board, circle, false).elevation == .high;
}

fn anySees(reader: *const Reader, attack: Attack) bool {
    for (attack.acting_models) |actor| {
        if (reader.modelVisible(actor, attack.target)) return true;
    }
    return false;
}
