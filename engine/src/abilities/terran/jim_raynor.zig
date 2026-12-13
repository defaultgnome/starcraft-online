//! Abilities the Jim Raynor Unit prints, upgrades included: add one here.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const remember = shared.remember;

// Distances in 1/100 inch, as the cards print them.
const freedom_fighters_distance = 800;
const orders_distance = 800;

pub const freedom_fighters: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = freedomFightersAnswer,
};
pub const orders: Ability = .{
    .kind = .active,
    .option_count = @typeInfo(OrdersOption).@"enum".field_names.len,
    .cost = ordersCost,
    .check = ordersCheck,
    .target_kind = .unit,
    .resolve = ordersResolve,
};

/// Orders, in the order the card lists its effects.
const OrdersOption = enum(u8) { critical_hit, no_penalty, clear_marker };

fn freedomFightersAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .objective_supply) return;
    const raynor = holder.owner.owner.unit;
    const asked = &question.objective_supply;
    if (reader.isEnemy(raynor, asked.unit)) return;
    const near = raynor == asked.unit or
        reader.unitWithin(raynor, asked.unit, freedom_fighters_distance);
    if (near) asked.floor = @max(asked.floor, 1);
}

fn ordersCost(_: *const Reader, use: abilities.Use) u8 {
    const option: OrdersOption = @fromBackingInt(use.option);
    return switch (option) {
        .critical_hit, .no_penalty => 1,
        .clear_marker => 2,
    };
}

fn ordersCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{
        .side = .other_friend,
        .tag = .biological,
        .measured = false,
    };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const friend = aim.namedUnit(use);
    const option: OrdersOption = @fromBackingInt(use.option);
    const marked = reader.unit(friend).activated_in != null;
    if (option == .clear_marker and !marked) return .target_illegal;
    return reader.targetRefusal(use.owner, friend, orders_distance, .{});
}

fn ordersResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const friend = use.targets[0].unit;
    const option: OrdersOption = @fromBackingInt(use.option);
    switch (option) {
        // R-099
        .critical_hit => try ctx.addEffect(friend, .{
            .source = .orders,
            .kind = .{ .weapon_keyword = .{
                .weapon = null,
                .keyword = .{ .critical_hit = 2 },
                .first_only = true,
            } },
        }),
        // Tactical Retreat's words exactly. Under its name, as a second Orders Effect would
        // replace the CRITICAL HIT one on the same Unit (R-047).
        .no_penalty => try remember(ctx, .tactical_retreat, friend),
        .clear_marker => try ctx.clearActivation(friend),
    }
}
