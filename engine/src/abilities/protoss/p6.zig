//! Protoss abilities, batch P6, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.
//!
//! Abilities that decide who acts call `activation_order.zig` directly where `Ctx` has no
//! forward for the hook.

const abilities = @import("../../abilities.zig");
const eligibility = @import("../../query/eligibility.zig");
const activation_order = @import("../activation_order.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const GameView = @import("../../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// Khassar de Templari: "then suffers NON-LETHAL DAMAGE (3)".
const khassar_non_lethal = 3;
/// Executor's Will: "Target two Enemy Units", and "Activate two Friendly Units consecutively".
const will_targets = 2;
const will_activations = 2;

pub const bound_by_the_khala: Ability = .{
    .kind = .active,
    // R-170
    .own_reserves_targets = true,
    .check = boundCheck,
    .resolve = boundResolve,
};
pub const executors_will_written: Ability = .{
    .kind = .active,
    // Two Units cannot be tried out by the listing; with no indicator size, it is not listed.
    .open_aim = true,
    .gate = willGate,
    .check = willCheck,
    .resolve = willResolve,
    .triggers = &.{.activation_ending},
    .eligible = enemyEndsAssaultActivation,
    .on = willHeard,
};
pub const executors_will = Ability.sizedBy(&.{.faction_indicator}, executors_will_written);
pub const khassar_de_templari: Ability = .{
    .kind = .active,
    .gate = beforeActionGate,
    .check = khassarCheck,
    .resolve = khassarResolve,
};
// Blocked (D12): no Unit profile for the Pylon it sets, so nothing can be set, and the Pylon's
// Structure ability, which the text names, is not written down anywhere.
pub const pylon_warp_in = Ability.todo(.active);

/// R-115: "one other Friendly Unit eligible to Activate in the current Phase", named now.
fn boundCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const target = use.targets[0].unit;
    if (target == use.acting_unit.? or reader.owner(target) != use.player) {
        return .target_illegal;
    }
    return if (eligibility.unitMayActivate(reader.view, target)) null else .target_illegal;
}

fn boundResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.forceNextActivation(use.targets[0].unit);
}

/// Room for the two indicators, and two Enemy Units on the battlefield to target.
fn willGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (tokens.refusal(reader.view, will_targets)) |why| return why;
    var enemies: u8 = 0;
    for (reader.view.units) |unit| {
        if (unit.owner != use.player and unit.onBattlefield()) enemies += 1;
        if (enemies == will_targets) return null;
    }
    return .target_illegal;
}

/// "Target two Enemy Units on the battlefield (Line of Sight is not required)."
fn willCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (willGate(reader, use)) |why| return why;
    if (use.targets.len != will_targets) return .target_illegal;
    for (use.targets, 0..) |target, index| {
        if (target != .unit) return .target_illegal;
        if (reader.owner(target.unit) == use.player) return .target_illegal;
        for (use.targets[0..index]) |earlier| {
            if (earlier.unit == target.unit) return .target_illegal;
        }
        const refused = reader.targetRefusal(use.owner, target.unit, null, .{
            .line_of_sight = false,
        });
        if (refused) |why| return why;
    }
    const size = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    for (use.targets) |target| {
        if (indicatorSpot(reader, target.unit, size) == null) return .end_illegal;
    }
    return null;
}

/// Each indicator is Tassadar's token, so it goes if he does (rules 7.4). The Effect on its
/// Unit names it and hears the Unit's Activation end.
fn willResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const size = tokens.radius(.faction_indicator).?;
    for (use.targets) |target| {
        const id = tokens.nextId(ctx.exec.view());
        try ctx.addToken(.{
            .id = id,
            .kind = .faction_indicator,
            .owner = use.player,
            .from_unit = use.acting_unit,
            .circle = indicatorSpot(&ctx.reader, target.unit, size).?,
        });
        try ctx.addEffect(target.unit, .{
            .source = .executors_will,
            .from_unit = use.acting_unit,
            .kind = .{ .ability_defined = .{ id, 0 } },
        });
    }
}

/// R-169: "next to" the Unit is in Base contact with its first Model, at the first spot wholly
/// on the battlefield. A Faction Indicator is a marker, which occupies nothing (rules 7.3.2).
fn indicatorSpot(reader: *const Reader, unit: ids.UnitId, size: i32) ?geometry.Circle {
    const base = reader_file.circleOf(reader.unit(unit).models[0]);
    const contact = geometry.contact_spots;
    for (0..contact.direction_count) |index| {
        const centre = contact.touching(base, size, @intCast(index));
        const circle: geometry.Circle = .{ .centre = centre, .radius = size };
        if (tokens.placeable(reader, circle, .{}) == null) return circle;
    }
    return null;
}

/// "During the next Assault Phase", any Enemy Unit's Activation ending: the Effects of this
/// player's marks hear it. The Effects last to the End of the Round, the Phase they wait for.
fn enemyEndsAssaultActivation(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.effect == null or reader.view.phase != .assault) return false;
    return reader.owner(occasion.trigger.activation_ending.unit) != occasion.player;
}

/// The first mark to hear it does all: if the Unit ending its Activation is marked and its
/// indicator remains, the player's next two Activations follow one another (R-164, R-168);
/// either way both indicators and marks go, which the other mark's Effect then finds gone.
fn willHeard(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const ending = occasion.trigger.activation_ending.unit;
    if (markRemains(&ctx.reader, occasion.player, ending)) {
        try activation_order.activateConsecutively(ctx, occasion.player, will_activations);
    }
    for (ctx.exec.view().tokens) |token| {
        if (token.ability != .executors_will or token.owner != occasion.player) continue;
        try ctx.removeToken(token.id);
    }
    for (ctx.exec.view().units) |unit| {
        if (markOf(&ctx.reader, occasion.player, unit.id) == null) continue;
        try ctx.removeEffect(unit.id, .executors_will);
    }
}

/// The indicator id of `player`'s mark on `unit`, if it bears one.
fn markOf(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) ?u16 {
    for (reader.unit(unit).effects) |held| {
        if (held.source != .executors_will) continue;
        const maker = held.from_unit orelse continue;
        if (reader.owner(maker) != player) continue;
        return @intCast(held.kind.ability_defined[0]);
    }
    return null;
}

fn markRemains(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) bool {
    const id = markOf(reader, player, unit) orelse return false;
    for (reader.view.tokens) |token| {
        if (token.id == id) return true;
    }
    return false;
}

/// "Instead of performing an action" (R-101): only while the Action is still to take.
fn beforeActionGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (eligibility.actionTaken(reader.view, use.acting_unit.?)) .not_eligible_now else null;
}

/// "One other Friendly Biological Unit that has already been Activated this Phase", which has
/// an action of the Phase to take (R-116).
fn khassarCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (beforeActionGate(reader, use)) |why| return why;
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const target = use.targets[0].unit;
    if (target == use.acting_unit.? or reader.owner(target) != use.player) {
        return .target_illegal;
    }
    if (!reader.onBattlefield(target)) return .target_illegal;
    if (!reader.hasTag(target, .biological)) return .target_illegal;
    if (!reader.activatedThisPhase(target)) return .target_illegal;
    return if (mayBorrow(reader.view, use.acting_unit.?, target)) null else .not_eligible_now;
}

/// As the Unit activates (the `activation` Decision), its Unit Turn opens before the use
/// borrows, so the listing judges it as open.
fn mayBorrow(view: *const GameView, acting: ids.UnitId, target: ids.UnitId) bool {
    const top = view.decisionTop() orelse return false;
    if (top == .activation) return eligibility.canBorrowFrom(view, acting, target);
    return eligibility.canBorrow(view, target);
}

/// The Borrowed Action opens first, so that a window the active Unit's Action starting opens
/// (a HIDDEN lost) is answered before it, not after; and it opens while `canBorrow` still holds,
/// as the check found it.
fn khassarResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try activation_order.borrowActionThen(ctx, use.targets[0].unit, .{
        .non_lethal = khassar_non_lethal,
    });
    try ctx.consumeAction();
}
