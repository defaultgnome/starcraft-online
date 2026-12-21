//! Helpers more than one Protoss ability file uses.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const data = @import("data");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const lists = @import("../../lists.zig");
const reader_file = @import("../reader.zig");
const tokens = @import("../tokens.zig");
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Token = @import("../../token.zig").Token;
const Trigger = @import("../../trigger.zig").Trigger;
const WeaponPhase = @import("../../effect.zig").WeaponPhase;

// Distances in 1/100 inch, as the cards print them.
pub const blink_distance = 600;

/// Where the Leading Model goes is judged by the PLACE itself.
pub fn pathCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (use.path == null) .end_illegal else null;
}

/// Why the use's `count` points cannot each take a token of `kind` as `rule` asks, none on
/// another.
pub fn spotsRefusal(
    reader: *const Reader,
    use: abilities.Use,
    kind: Token.Kind,
    count: u8,
    rule: tokens.Rule,
) ?Rejection {
    if (use.targets.len != count) return .target_illegal;
    for (use.targets) |target| {
        if (target != .point) return .target_illegal;
    }
    const size = tokens.base(kind) orelse return .ability_not_implemented;
    if (tokens.refusal(reader.view, count)) |why| return why;
    for (use.targets, 0..) |target, index| {
        const circle = size.at(target.point, use.facingAt(index, 0));
        if (tokens.placeable(reader, circle, rule)) |why| return why;
        for (use.targets[0..index], 0..) |earlier, before| {
            const other = size.at(earlier.point, use.facingAt(before, 0));
            if (geometry.circlesOverlap(circle, other)) return .end_illegal;
        }
    }
    return null;
}

/// Sets a token of `kind` on each point of the use.
pub fn setTokens(
    ctx: *Ctx,
    use: abilities.Use,
    kind: Token.Kind,
    from_unit: ?ids.UnitId,
) Ctx.Error!u16 {
    const size = tokens.base(kind).?;
    var last: u16 = undefined;
    for (use.targets, 0..) |target, index| {
        last = try ctx.addToken(.{
            .kind = kind,
            .owner = use.player,
            .from_unit = from_unit,
            .circle = size.at(target.point, use.facingAt(index, 0)),
            .displacement = kind == .shade,
        });
    }
    return last;
}

/// "Anywhere on the battlefield".
pub fn indicatorCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .faction_indicator, 1, .{});
}

/// A card's indicator belongs to no Unit.
pub fn indicatorResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try setTokens(ctx, use, .faction_indicator, use.owner.unitOrNull());
}

/// "When this Unit is selected as the target of an attack".
pub fn targetedEligible(_: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.owner.unitOrNull() orelse return false;
    return occasion.trigger.attack_declared.target == unit;
}

/// An enemy's attack on `guard`, or on a friend it sees within `distance`.
pub fn coversFriend(
    reader: *const Reader,
    guard: ids.UnitId,
    attack: Trigger.Attack,
    distance: i32,
) bool {
    if (!reader.isEnemy(guard, attack.unit)) return false;
    if (reader.isEnemy(guard, attack.target)) return false;
    if (attack.target == guard) return true;
    if (!reader.unitWithin(guard, attack.target, distance)) return false;
    return reader.unitVisible(guard, attack.target);
}

/// HIDDEN until the Unit performs another action (R-100).
pub fn shadowsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .status_grant = .hidden },
        .expires = .until_action,
    });
}

pub const Attack = struct {
    weapon: *@FieldType(Question, "weapon"),
    target: ids.UnitId,
};

/// A question about the holder's own weapon aimed at a Unit.
pub fn attackOf(holder: abilities.Holder, question: *Question) ?Attack {
    const unit = holder.ownerUnit() orelse return null;
    if (question.* != .weapon or question.weapon.attacker != unit) return null;
    const target = question.weapon.target orelse return null;
    return .{ .weapon = &question.weapon, .target = target };
}

pub fn hasWeapon(
    reader: *const Reader,
    id: ids.UnitId,
    gun: data.WeaponId,
    phase: WeaponPhase,
) bool {
    const carried = reader.loadout(id);
    for (carried.slots()) |slot| {
        if (slot.weapon.phase == phase and slot.weapon.id == gun) return true;
    }
    return false;
}

/// The total lost Supply of the player's Units: each one's initial Supply Value (its card's
/// bracket for the Models it began with) less its Current Supply Value. A Destroyed Unit has lost
/// all of it.
pub fn lostSupply(reader: *const Reader, player: ids.PlayerId) u16 {
    var lost: u16 = 0;
    for (reader.view.units) |held| {
        if (held.owner != player or held.model_count_starting == 0) continue;
        const initial = lists.bracketSupply(reader.profile(held.id), held.model_count_starting);
        lost +|= initial -| reader.currentSupply(held.id);
    }
    return lost;
}

/// Whether `unit` stood within `distance` (1/100 inch) of any of the Circles `stood`: where the
/// Unit that lost Supply was before the loss, which may have Destroyed it.
pub fn stoodWithin(
    reader: *const Reader,
    unit: ids.UnitId,
    stood: []const geometry.Circle,
    distance: i32,
) bool {
    for (reader.unit(unit).models) |model| {
        const from = reader_file.circleOf(model);
        for (stood) |circle| {
            if (geometry.circlesWithin(from, circle, distance)) return true;
        }
    }
    return false;
}
