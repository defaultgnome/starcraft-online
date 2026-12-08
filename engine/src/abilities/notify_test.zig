//! Notifying: a Choice that waits beneath a Reaction Window. Tested here and not through `step`,
//! which dismisses the window by a command of its own.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const Exec = @import("../exec.zig").Exec;
const stack = @import("../decision_stack.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const Ctx = @import("ctx.zig").Ctx;
const Decision = @import("../decision.zig").Decision;
const GameScenario = @import("../GameScenario.zig");
const Rejection = @import("../rejection.zig").Rejection;
const at = GameScenario.at;
const expectEqual = std.testing.expectEqual;

const table: Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn feedBack(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const resolved = occasion.trigger.ability_resolved;
    if (resolved.from_card or resolved.unit != occasion.carrier) return;
    try ctx.nonLethalDamage(occasion.carrier.?, 1);
}

fn allow(_: *const @import("reader.zig").Reader, _: abilities.Use) ?Rejection {
    return null;
}

fn stimAnswered(_: *Ctx, _: Ctx.Waiting, _: u8) Ctx.Error!void {}

/// Asks a Choice, then opens a Reaction Window above it, as an ability that deals Damage after
/// asking would.
fn stimAskAndOpen(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.choose(.{ .player = use.player, .option_count = 2, .default = 0 }, stimAnswered);
    const window: Decision = .{ .reaction_window = .{
        .player = 0,
        .trigger = .unspecified,
    } };
    try stack.ask(ctx.exec, window, .{ .@"resume" = .{ .scoring = .{} } });
}

fn feedingBackBeneath(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .feedback => .{ .kind = .passive, .triggers = &.{.ability_resolved}, .on = feedBack },
        .stimpack => .{
            .kind = .active,
            .check = allow,
            .resolve = stimAskAndOpen,
        },
        else => abilities.ability(id),
    };
}

test "an ability whose Choice waits beneath a Reaction Window resolves once, when answered" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{ .at = &.{at(1000, 1000)} });
    const marines = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.apply(.{ .effect_added = .{ .unit = marines, .effect = .{
        .source = .feedback,
        .from_unit = templar,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    const use: abilities.Use = .{
        .player = 1,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    const lookup = feedingBackBeneath;
    s.useAbilities(&lookup);
    try expectEqual(null, try s.resolve(use));
    try expectEqual(0, s.unitOf(marines).damage);
    // The window is declined and its offer has nothing more to ask.
    var exec = Exec.init(s.arena.allocator(), &s.state);
    try stack.dismiss(&exec);
    _ = stack.next(&exec).?;
    try expectEqual(0, s.unitOf(marines).damage);
    s.useAbilities(&lookup);
    try expectEqual(null, try s.choose(1, 1));
    try expectEqual(1, s.unitOf(marines).damage);
}
