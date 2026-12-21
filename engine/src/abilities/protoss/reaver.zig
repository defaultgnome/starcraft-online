//! Abilities the Reaver Unit prints, upgrades included: add one here. `todo` marks an ability
//! not written yet.
//!
//! Its three Scarabs are the same ability on three Summoned Units (`summonScarab`).

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const command = @import("../../command.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the cards print them.
const large_gap = 300;
const large_removes_size_max = 1;
const triangulation_distance = 500;

/// The Reaver's Special Ability "can be used again": needs the engine to take a use back off the
/// Unit's record.
pub const microfactory: Ability = Ability.todo(.active);
/// Needs a Unit's own Active Ability to say it works in Reserves (`usable_in_reserves` is asked
/// of passives alone), and the engine to end the Unit's Activation after an indicator Deploy.
pub const shuttle: Ability = Ability.todo(.active);

pub const limited_artificial_intelligence: Ability = .{ .kind = .passive };
pub const phasing_scarab: Ability = scarabAbility(.phasing_scarab);
pub const reaver_large: Ability = .{ .kind = .passive, .answer = largeAnswer };
pub const scarab: Ability = scarabAbility(.scarab);
pub const siege_triangulation: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .move = triangulation_distance },
    .target_kind = .unit,
    .check = triangulationCheck,
    .resolve = triangulationResolve,
};
pub const solarite_scarab: Ability = scarabAbility(.solarite_scarab);

/// The SUMMON of one Scarab: set beside the Reaver, and the player is then asked for its optional
/// Move.
fn scarabAbility(comptime profile: data.UnitProfileId) Ability {
    const made = struct {
        fn resolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
            try ctx.summon(profile, use.acting_unit.?, use.path.?);
            try ctx.askInput(.{ .player = use.player, .kind = .path }, move);
        }

        fn move(
            ctx: *Ctx,
            waiting: Ctx.Waiting,
            answer: command.Command.AbilityInput,
        ) Ctx.Error!void {
            if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
            if (answer.decline) return;
            const path = answer.path orelse return ctx.refuse(.end_illegal);
            const summoned = newestSummoned(&ctx.reader, waiting.acting_unit.?, profile) orelse
                return;
            const speed = ctx.reader.profile(summoned).speed_inches.?;
            try ctx.performMove(summoned, path, @as(i32, speed) * 100);
        }
    };
    return .{
        .kind = .active,
        .open_aim = true,
        .takes_path = true,
        // Judged only when used: SUMMON sets a new Unit.
        .path_rule = .morph,
        .gate = summonGate,
        .check = summonCheck,
        .resolve = made.resolve,
    };
}

/// Limited Artificial Intelligence: a parent to any SUMMONED Unit cannot SUMMON another one.
fn summonGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const reaver = use.acting_unit.?;
    for (reader.view.units) |held| {
        if (held.id == reaver or held.summoned_by != reaver or !held.onBattlefield()) continue;
        return .not_eligible_now;
    }
    return null;
}

fn summonCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (summonGate(reader, use)) |why| return why;
    return if (use.path == null) .target_illegal else null;
}

/// The Scarab of `profile` the Reaver summoned last, if it is still on the battlefield.
fn newestSummoned(
    reader: *const Reader,
    parent: ids.UnitId,
    profile: data.UnitProfileId,
) ?ids.UnitId {
    var found: ?ids.UnitId = null;
    for (reader.view.units) |held| {
        if (held.profile != profile or held.summoned_by != parent) continue;
        if (held.onBattlefield()) found = held.id;
    }
    return found;
}

fn isScarab(profile: data.UnitProfileId) bool {
    return profile == .scarab or profile == .solarite_scarab or profile == .phasing_scarab;
}

/// "A Scarab, Solarite Scarab or Phasing Scarab created by this Unit".
fn triangulationCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const held = reader.unit(use.targets[0].unit);
    if (!isScarab(held.profile) or held.summoned_by != use.acting_unit.?) return .target_illegal;
    if (!held.onBattlefield()) return .target_illegal;
    return if (use.path == null) .end_illegal else null;
}

/// The Move is judged as it is made: a refused one refuses the command.
fn triangulationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.performMove(use.targets[0].unit, use.path.?, triangulation_distance);
}

fn largeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .movement_rules) return;
    question.movement_rules.gap_clearance = large_gap;
    question.movement_rules.removes_size_max = large_removes_size_max;
}
