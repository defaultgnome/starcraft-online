//! Abilities of the Protoss Faction cards: add one here.
//! `todo` marks an ability not written yet.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const cards = @import("../cards.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const questions = @import("../../rules/question.zig");
const Question = questions.Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const set_structure = @import("../set_structure.zig");
const shared = @import("shared.zig");
const indicatorCheck = shared.indicatorCheck;
const setTokens = shared.setTokens;

// Might of the Nerazim's `ability_defined`: whether its first-weapon grant is still to spend.
// Spending leaves the marker `questions.Spend.lasts` describes, whose second value is 0.
const unspent = 1;

// Distances in 1/100 inch, as the cards print them.
const mass_recall_distance = 600;
/// The most Daeuhl takes off the Total Damage.
const daeuhl_reduction_max = 2;

/// Our Duty Is Unending: "up to two".
const our_duty_cards_max = 2;

pub const daeuhl: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = daeuhlEligible,
    .for_unit = damaged,
    .resolve = daeuhlResolve,
};
pub const darkness_descends: Ability = .{
    .kind = .active,
    .check = darknessCheck,
    .resolve = darknessResolve,
};
pub const mass_recall_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = indicatorCheck,
    .target_kind = .point,
    .resolve = massRecallResolve,
};
pub const mass_recall = Ability.sizedBy(&.{.faction_indicator}, mass_recall_written);
pub const might_of_the_nerazim: Ability = .{
    .kind = .reaction,
    .triggers = &.{.hidden_lost},
    .eligible = mightEligible,
    .resolve = mightResolve,
    .answer = mightAnswer,
};
pub const our_duty_is_unending: Ability = .{
    .kind = .active,
    .check = ourDutyCheck,
    .target_kind = .card,
    .resolve = ourDutyResolve,
};
pub const pylon_warp_in: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .set_unit = .{ .profile = .pylon, .rule = set_structure.rule } },
    .futile = pylonStanding,
    .check = pylonCheck,
    .resolve = pylonResolve,
};

/// Total lost Supply 4 or more: PRECISION (1); 6 or more: CRITICAL HIT (1) too.
pub const chain_of_ascension: Ability = .{ .kind = .passive, .answer = chainAnswer };
pub const proxy_pylon: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .set_unit = .{ .profile = .tal_darim_pylon, .rule = set_structure.rule } },
    .futile = proxyStanding,
    .check = proxyCheck,
    .resolve = proxyResolve,
};

const chain_precision_lost = 4;
const chain_critical_lost = 6;

/// "All your Units' first used weapons": the first Batch each of them declares in the Round. The
/// Effect the spend leaves on the attacker is the record that it was used.
fn chainAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .weapon) return;
    const asked = &question.weapon;
    const player = holder.owner.player;
    if (reader.owner(asked.attacker) != player) return;
    if (reader.findEffect(asked.attacker, .chain_of_ascension) != null) return;
    const spent: questions.Spend = .{ .source = .chain_of_ascension, .lasts = .end_of_round };
    // The first Batch is recorded whether or not it earns a keyword.
    asked.spend(spent);
    const lost = shared.lostSupply(reader, player);
    if (lost < chain_precision_lost) return;
    asked.addKeywordOnce(.{ .precision = 1 }, spent);
    if (lost >= chain_critical_lost) asked.addKeywordOnce(.{ .critical_hit = 1 }, spent);
}

fn proxyCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.check(reader, use, .tal_darim_pylon);
}

fn proxyStanding(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.standing(reader, use, .tal_darim_pylon);
}

/// Its Effect is the Pylon's own (`pylon_warp_in`): `Reader.setThisRound` reads that one, so
/// the Pylon set this Round has no Special Abilities (Structure excepted).
fn proxyResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try set_structure.resolve(ctx, use, .tal_darim_pylon, .pylon_warp_in);
}

fn pylonCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.check(reader, use, .pylon);
}

fn pylonStanding(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.standing(reader, use, .pylon);
}

fn pylonResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try set_structure.resolve(ctx, use, .pylon, .pylon_warp_in);
}

fn mightEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const revealed = occasion.trigger.hidden_lost.unit;
    return reader.owner(revealed) == occasion.player and reader.onBattlefield(revealed);
}

/// One Effect for both bonuses, since a second of the same source would replace it (R-047).
fn mightResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.trigger.?.hidden_lost.unit, .{
        .source = .might_of_the_nerazim,
        .kind = .{ .ability_defined = .{ 0, unspent } },
    });
}

fn mightAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    switch (question.*) {
        // Only the subject's own Effects are asked about its Speed.
        .speed => |*tally| tally.addBuff(2),
        .weapon => |*weapon| {
            // A weapon asks its target's Effects too.
            if (weapon.attacker != held.unit) return;
            if (held.effect.kind.ability_defined[1] != unspent) return;
            const source: data.AbilityId = .might_of_the_nerazim;
            weapon.addKeywordOnce(
                .{ .critical_hit = 2 },
                .{ .source = source, .lasts = .end_of_round },
            );
        },
        else => {},
    }
}

/// R-124: a Unit with any Model within reach; its Activation Marker stays, and a Biological
/// Structure does too (`Ctx.returnToReserves`).
fn massRecallResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const indicator = try setTokens(ctx, use, .faction_indicator, null);
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.units) |unit| {
        if (unit.owner != use.player or !unit.onBattlefield()) continue;
        if (ctx.reader.profile(unit.id).faction != .protoss) continue;
        if (!ctx.reader.tokenWithin(unit.id, indicator, mass_recall_distance)) continue;
        try ctx.returnToReserves(unit.id);
    }
}

fn darknessCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (reader.hasTag(use.acting_unit.?, .biological)) null else .target_illegal;
}

fn darknessResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .darkness_descends,
        .kind = .{ .status_grant = .hidden },
    });
}

fn ourDutyCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len == 0 or use.targets.len > our_duty_cards_max) return .target_illegal;
    for (use.targets, 0..) |target, index| {
        if (target != .card) return .target_illegal;
        for (use.targets[0..index]) |earlier| {
            if (earlier.card == target.card) return .target_illegal;
        }
        if (cards.readyRefusal(reader.view, use.player, target.card, .any)) |why| return why;
    }
    return null;
}

fn ourDutyResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    for (use.targets) |target| {
        try ctx.readyCard(use.player, target.card, .any);
    }
}

/// A friendly Unit whose Total Damage can still come down.
fn daeuhlEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const damage = occasion.trigger.damage_total;
    if (reader.owner(damage.unit) != occasion.player) return false;
    return reader.unit(damage.unit).damage +| damage.amount > 1;
}

fn damaged(trigger: Trigger) ids.UnitId {
    return trigger.damage_total.unit;
}

/// The Total Damage includes what the Unit already has (FAQ), and stays at least 1.
fn daeuhlResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const damage = use.trigger.?.damage_total;
    const total = ctx.reader.unit(damage.unit).damage +| damage.amount;
    try ctx.reducePendingDamage(@min(daeuhl_reduction_max, total - 1));
}
