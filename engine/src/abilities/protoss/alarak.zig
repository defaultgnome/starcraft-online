//! Abilities the Alarak Unit prints: add one here. `todo` marks an ability not written yet.
//!
//! Highlord of the Tal'darim Empowers them all once the player has lost 6 Supply (`empowered`).

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");

// Distances in 1/100 inch, as the cards print them.
const reach = 800;

/// The Damage the targeted Friendly Unit suffers, in all four abilities.
const friend_damage = 2;

/// Highlord of the Tal'darim: the total lost Supply from which each of its effects holds.
const impact_lost = 2;
const instant_lost = 4;
const empowered_lost = 6;
const impact_extra_dice = 3;

const sacrifice_reduction = 2;
const sacrifice_reduction_empowered = 3;
const wave_hits = 4;
const wave_hits_empowered = 6;
/// Run Action distances.
const wrath_run = 400;
const wrath_run_empowered = 600;
const empower_rate = 4;
const empower_rate_empowered = 6;

pub const destruction_wave: Ability = .{
    .kind = .active,
    // Two Units: a combination cannot be tried out.
    .open_aim = true,
    .target_kind = .unit,
    .check = waveCheck,
    .resolve = waveResolve,
};
pub const empower_me: Ability = .{
    .kind = .active,
    .check = friendCheck,
    .target_kind = .unit,
    .resolve = empowerResolve,
};
pub const highlord_of_the_tal_darim: Ability = .{ .kind = .passive, .answer = highlordAnswer };
pub const sacrifice: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = sacrificeEligible,
    .check = sacrificeCheck,
    .target_kind = .unit,
    .resolve = sacrificeResolve,
};
pub const wrath_of_the_highlord: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    // The 4" Run Action; Empowered it is 6", which the Move itself enforces.
    .path_rule = .{ .move = wrath_run_empowered },
    .gate = aim.unengaged,
    .check = wrathCheck,
    .target_kind = .unit,
    .resolve = wrathResolve,
};

/// "When Empowered": the player's total lost Supply is 6 or more.
fn empowered(reader: *const Reader, alarak: ids.UnitId) bool {
    return shared.lostSupply(reader, reader.owner(alarak)) >= empowered_lost;
}

/// Alarak's own IMPACT and weapons.
fn highlordAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const alarak = holder.ownerUnit() orelse return;
    switch (question.*) {
        .impact => |*asked| {
            if (asked.attacker != alarak or asked.dice_per_model == 0) return;
            if (shared.lostSupply(reader, reader.owner(alarak)) < impact_lost) return;
            asked.dice_per_model +|= impact_extra_dice;
        },
        .weapon => |*asked| {
            if (asked.attacker != alarak) return;
            if (shared.lostSupply(reader, reader.owner(alarak)) < instant_lost) return;
            asked.addKeyword(.instant);
        },
        else => {},
    }
}

/// "Another Friendly Biological Unit Within 8"".
fn friendRule(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .other_friend, .tag = .biological, .range = reach };
    return aim.oneUnitRefusal(reader, use, rule);
}

fn friendCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return friendRule(reader, use);
}

/// The friend, then an Enemy Unit Within 8" of this Unit.
fn waveCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 2 or use.targets[1] != .unit) return .target_illegal;
    var friend = use;
    friend.targets = use.targets[0..1];
    if (friendRule(reader, friend)) |why| return why;
    const enemy = use.targets[1].unit;
    if (!reader.isEnemy(use.acting_unit.?, enemy)) return .target_illegal;
    return reader.targetRefusal(use.owner, enemy, reach, .{});
}

fn waveResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const strong = empowered(&ctx.reader, use.acting_unit.?);
    const hits: u8 = if (strong) wave_hits_empowered else wave_hits;
    try ctx.damage(use.targets[0].unit, friend_damage);
    try ctx.hits(.{ .unit = use.targets[1].unit, .count = hits, .damage = 1 });
}

fn wrathCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (friendRule(reader, use)) |why| return why;
    return if (use.path == null) .end_illegal else null;
}

/// The Run is judged as it is made: a refused one refuses the command. It is a Move Action in
/// the engine (`Ctx.extraMove`), as no Run is given besides the Unit's own.
fn wrathResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const alarak = use.acting_unit.?;
    const distance: i32 = if (empowered(&ctx.reader, alarak)) wrath_run_empowered else wrath_run;
    try ctx.damage(use.targets[0].unit, friend_damage);
    try ctx.extraMove(alarak, use.path.?, distance);
}

/// BUFF RoA lasts the Round: the Bane Blades are a Combat weapon, used a Phase after this.
fn empowerResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const alarak = use.acting_unit.?;
    const rate: u8 = if (empowered(&ctx.reader, alarak)) empower_rate_empowered else empower_rate;
    try ctx.damage(use.targets[0].unit, friend_damage);
    try ctx.addEffect(alarak, .{
        .source = .empower_me,
        .kind = .{ .weapon_buff = .{
            .weapon = .bane_blades,
            .change = .{ .characteristic = .rate_of_attack, .amount = rate },
        } },
    });
}

/// Alarak receives Damage, and another Friendly Biological Unit is Within 8" to take two.
fn sacrificeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const alarak = occasion.owner.unitOrNull() orelse return false;
    const damage = occasion.trigger.damage_total;
    if (damage.unit != alarak or damage.amount == 0) return false;
    for (reader.view.units) |other| {
        if (other.id == alarak or other.owner != occasion.player) continue;
        if (!reader.hasTag(other.id, .biological)) continue;
        if (reader.targetRefusal(occasion.owner, other.id, reach, .{}) == null) return true;
    }
    return false;
}

fn sacrificeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (friendRule(reader, use)) |why| return why;
    // A Reaction has no acting Unit: "another" is told from the Unit whose ability it is.
    return if (aim.namedUnit(use) == use.owner.unitOrNull()) .target_illegal else null;
}

/// The Damage Alarak receives comes off the Total Damage, never more than he was dealt.
fn sacrificeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const alarak = use.owner.unitOrNull().?;
    const amount = use.trigger.?.damage_total.amount;
    const cut: u16 = if (empowered(&ctx.reader, alarak))
        sacrifice_reduction_empowered
    else
        sacrifice_reduction;
    try ctx.reducePendingDamage(@min(cut, amount));
    try ctx.damage(use.targets[0].unit, friend_damage);
}
