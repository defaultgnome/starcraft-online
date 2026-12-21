//! Abilities the Reaver Unit prints, upgrades included: add one here. `todo` marks an ability
//! not written yet.
//!
//! Its three Scarabs are the same ability on three Summoned Units (`summonScarab`).

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const arrival = @import("../arrival.zig");
const command = @import("../../command.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const tokens = @import("../tokens.zig");

// Distances in 1/100 inch, as the cards print them.
const large_gap = 300;
const shuttle_enemy_distance = 1000;
const large_removes_size_max = 1;
const triangulation_distance = 500;

/// R-209: only the ability named Scarab. The grant buys one use: the Scarab's resolve ends it.
pub const microfactory: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = microfactoryResolve,
};
/// Set from Reserves (`in_reserves`); its Activation ends there. At the End of the Round the
/// player may Deploy the Reaver base-to-base with the indicator. Like Ventral Sacs it waits for
/// the data to size a Faction Indicator.
pub const shuttle = Ability.sizedBy(&.{.faction_indicator}, shuttle_written);

pub const limited_artificial_intelligence: Ability = .{ .kind = .passive };
pub const phasing_scarab: Ability = scarabAbility(.phasing_scarab);
pub const reaver_large: Ability = .{ .kind = .passive, .answer = largeAnswer };
pub const scarab: Ability = scarabAbility(.scarab);
pub const shuttle_written: Ability = .{
    .kind = .active,
    .in_reserves = true,
    .open_aim = true,
    .target_kind = .point,
    .gate = aim.oneToken,
    .check = shuttleCheck,
    .resolve = shuttleResolve,
    .triggers = &.{.round_ending},
    .eligible = shuttleDue,
    .on = shuttleAsk,
};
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
            if (profile == .scarab) try ctx.removeEffect(use.acting_unit.?, .microfactory);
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

fn microfactoryResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .microfactory,
        .kind = .{ .use_again = .scarab },
    });
}

fn shuttleCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.beforeAction(reader, use)) |why| return why;
    return arrival.indicatorSpotRefusal(reader, use, shuttle_enemy_distance);
}

fn shuttleResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const reaver = use.acting_unit.?;
    const radius = tokens.radius(.faction_indicator).?;
    _ = try ctx.addToken(.{
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = reaver,
        .circle = .{ .centre = use.targets[0].point, .radius = radius },
    });
    try ctx.endActivation(reaver);
}

/// The Reaver is still in Reserves and its indicator stands.
fn shuttleDue(reader: *const Reader, occasion: abilities.Occasion) bool {
    const reaver = occasion.owner.unitOrNull() orelse return false;
    if (reader.onBattlefield(reaver) or reader.unit(reaver).destroyed) return false;
    return tokens.madeBy(reader.view, .faction_indicator, reaver) != null;
}

fn shuttleAsk(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const reaver = occasion.owner.unitOrNull().?;
    try ctx.askInput(.{
        .player = occasion.player,
        .kind = .generic,
        .indicator = tokens.madeBy(ctx.reader.view, .faction_indicator, reaver),
    }, shuttleDeploy);
}

/// The Unit named is the Reaver that set the indicator, still in Reserves, so nothing may record
/// it before its Deploy reveals it.
fn shuttleDeploy(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    if (answer.decline) {
        if (answer.path != null) return ctx.refuse(.end_illegal);
        if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
        return;
    }
    if (answer.targets.len != 1 or answer.targets[0] != .unit) return ctx.refuse(.target_illegal);
    const reaver = waiting.owner.unitOrNull() orelse return;
    if (answer.targets[0].unit != reaver) return ctx.refuse(.target_illegal);
    const token = tokens.madeBy(ctx.reader.view, .faction_indicator, reaver) orelse return;
    const path = answer.path orelse return ctx.refuse(.end_illegal);
    try arrival.deployAtIndicator(ctx, reaver, token, path);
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
