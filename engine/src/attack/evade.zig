//! Whether a target may make an Evade Roll against an attack (rules 8.7.4 step 4, 7.1.3,
//! Part 11). However many reasons grant one, it is rolled once.

const characteristics = @import("../rules/characteristics.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const unit_file = @import("../unit.zig");
const Event = @import("../event.zig").Event;
const Reader = @import("../abilities/reader.zig").Reader;

pub const Attack = struct {
    attacker: ids.UnitId,
    target: ids.UnitId,
    /// Not a close combat attack, IMPACT or HITS.
    ranged: bool,
    indirect_fire: bool,
    /// Where the attack comes from (R-058).
    acting_models: []const Event.ModelRef,
};

pub fn granted(reader: *const Reader, attack: Attack) bool {
    const target = attack.target;
    if (reader.hasStatus(target, .hidden)) return true;
    if (reader.hasStatus(target, .burrowed)) return true;
    if (attack.ranged) {
        if (reader.engaged(target)) return true;
        if (highGroundCover(reader, attack)) return true;
        if (attack.indirect_fire and !anySees(reader, attack)) return true;
    }
    var question: characteristics.Question = .{ .evade_granted = .{
        .defender = target,
        .attacker = attack.attacker,
    } };
    characteristics.ask(reader, target, &question);
    return question.evade_granted.granted;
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
    const circle: geometry.Circle = .{
        .centre = model.position,
        .radius = model.base.circle.radius,
    };
    return geometry.elevation.standing(board, circle, false).elevation == .high;
}

fn anySees(reader: *const Reader, attack: Attack) bool {
    for (attack.acting_models) |actor| {
        if (reader.modelVisible(actor, attack.target)) return true;
    }
    return false;
}
