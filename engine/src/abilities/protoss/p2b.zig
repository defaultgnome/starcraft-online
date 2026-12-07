//! Protoss abilities, batch P2B, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const data = @import("data");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Effect = @import("../../effect.zig").Effect;
const Exec = @import("../../exec.zig").Exec;
const Question = characteristics.Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const targeting = @import("../../attack/targeting.zig");
const WeaponPhase = @import("../../effect.zig").WeaponPhase;

/// Titan Killers: "Size 3 or larger".
const titan_size_min = 3;

// Might of the Nerazim's `ability_defined`: whether its first-weapon grant is still to spend.
// Spending leaves the marker `characteristics.Spend.lasts` describes, whose second value is 0.
const unspent = 1;

pub const ancient_pride: Ability = .{
    .kind = .active,
    .check = anyWeaponCheck,
    .resolve = ancientPrideResolve,
};
pub const ground_weapons: Ability = .{
    .kind = .active,
    .check = groundRangedCheck,
    .resolve = groundWeaponsResolve,
};
pub const might_of_the_nerazim: Ability = .{
    .kind = .reaction,
    .triggers = &.{.hidden_lost},
    .eligible = mightEligible,
    .resolve = mightResolve,
    .answer = mightAnswer,
};
pub const quick_strikes: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = quickStrikesResolve,
};
pub const resonating_glaives: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = resonatingGlaivesResolve,
};
pub const titan_killers: Ability = .{ .kind = .passive, .answer = titanKillersAnswer };
pub const weapons_of_the_firstborn: Ability = .{
    .kind = .active,
    .check = groundRangedCheck,
    .resolve = firstbornResolve,
};

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

// A grant is refused where the Unit carries no weapon it could change.

fn anyWeaponCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, null);
}

fn closeCombatCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .combat);
}

/// "The active Ground Unit's first Ranged Weapon".
fn groundRangedCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .ground)) return .target_illegal;
    return weaponCheck(reader, use, .assault);
}

/// No targets, and a weapon of `phase`; null is either.
fn weaponCheck(reader: *const Reader, use: abilities.Use, phase: ?WeaponPhase) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    const carried = targeting.loadoutOf(reader, use.acting_unit.?);
    for (carried.slots()) |slot| {
        if (phase == null or slot.weapon.phase == phase.?) return null;
    }
    return .target_illegal;
}

fn ancientPrideResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .keyword = .instant,
        .first_only = true,
    } });
}

fn groundWeaponsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .assault,
        .keyword = .{ .critical_hit = 1 },
        .first_only = true,
    } });
}

fn quickStrikesResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .{ .precision = 2 },
        .first_only = true,
    } });
}

fn resonatingGlaivesResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_buff = .{
        .weapon = "Glaive Cannon",
        .change = .{ .characteristic = .rate_of_attack, .amount = 1 },
    } });
}

fn firstbornResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_buff = .{
        .weapon = null,
        .phase = .assault,
        .change = .{ .characteristic = .range, .amount = 4 },
        .first_only = true,
    } });
}

/// Until the End of the Round, on the active Unit, sourced by the ability used.
fn grant(ctx: *Ctx, use: abilities.Use, kind: Effect.Kind) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{ .source = use.ability, .kind = kind });
}

fn mightEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const revealed = occasion.trigger.hidden_lost.unit;
    return reader.owner(revealed) == occasion.player and reader.onBattlefield(revealed);
}

/// One Effect for both bonuses, since a second of the same source would replace it (R-047).
fn mightResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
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

fn titanKillersAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .owner => |held| held,
        .effect, .token => return,
    };
    if (question.* != .weapon or question.weapon.phase != .combat) return;
    // A Unit's passive: no card prints it.
    if (question.weapon.attacker != held.owner.unit) return;
    const target = question.weapon.target orelse return;
    if (characteristics.size(reader, target) >= titan_size_min) question.weapon.damage_fixed = 2;
}
