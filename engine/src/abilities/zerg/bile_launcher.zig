//! Abilities the Bile Launcher Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const oneTokenRefusal = shared.oneTokenRefusal;
const setToken = shared.setToken;
const tokenAt = shared.tokenAt;

// Distances in 1/100 inch.
const bombard_range = 2400;
const bombard_spot_distance = 300;

pub const biological_structure: Ability = .{ .kind = .passive, .answer = structureAnswer };
pub const bombard_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = bombardCheck,
    .target_kind = .point,
    .resolve = bombardResolve,
    .triggers = &.{.attack_resolved},
    .on = bombardResolved,
    // The Bile Bomb token answers for the Unit that set it.
    .aura = true,
    .answer = bombardAnswer,
};
pub const bombard = Ability.sizedBy(&.{.bile_bomb}, bombard_written);
/// `Reader.onCreep` reads who prints it.
pub const source_of_creep: Ability = .{ .kind = .passive };

fn structureAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const own = switch (holder) {
        .owner => |owner| owner.owner.unit,
        .effect, .token => return,
    };
    if (question.* != .impact or question.impact.target != own) return;
    question.impact.immune = true;
}

fn bombardCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .bile_bomb, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = bombard_range },
    });
}

fn bombardResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var token = tokenAt(use, 0, .bile_bomb);
    token.displacement = true;
    try setToken(ctx, token);
}

/// A Bile Bomb attack near the token may ignore Range, Line of Sight and HIDDEN. Declaring one
/// marks the Bile Launcher (R-143).
fn bombardAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const token = switch (holder) {
        .token => |token| token,
        .owner, .effect => return,
    };
    if (token.kind != .bile_bomb) return;
    switch (question.*) {
        .range_origin => |*origin| {
            if (token.from_unit != origin.attacker) return;
            if (origin.weapon != .bile_bomb) return;
            origin.allowTokenSpotter(token.id, bombard_spot_distance);
            origin.line_of_sight_waived = true;
            origin.ignores_hidden = true;
        },
        .weapon => |*asked| {
            if (token.from_unit != asked.attacker) return;
            if (asked.id != .bile_bomb) return;
            const target = asked.target orelse return;
            if (!reader.tokenWithin(target, token.id, bombard_spot_distance)) return;
            // Changes nothing: it only records that the Batch used the token.
            asked.changeOnce(
                .{ .change = .{ .characteristic = .range, .amount = 0 }, .buff = true },
                .{ .source = .bombard, .lasts = .end_of_activation },
            );
        },
        else => {},
    }
}

/// The attack that used the token is over: a Creep Tumor takes its place.
fn bombardResolved(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    if (occasion.effect != null) return;
    const attack = occasion.trigger.attack_resolved;
    const unit = occasion.owner.unit;
    if (attack.unit != unit or attack.weapon != .bile_bomb) return;
    if (ctx.reader.findEffect(unit, .bombard) == null) return;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.tokens) |token| {
        // Removing it leaves the Creep Tumor.
        if (token.kind == .bile_bomb and token.from_unit == unit) try ctx.removeToken(token.id);
    }
    try ctx.removeEffect(unit, .bombard);
}
