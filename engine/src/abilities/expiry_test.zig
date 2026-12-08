//! Grants that end with the Round. White-box: the end is driven by `expiry.endGrants` itself.

const std = @import("std");
const engine = @import("../root.zig");
const expiry = @import("expiry.zig");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const nerazim: engine.CardState = .{ .card = .{ .faction = .nerazim } };

/// Zeratul under Darkness Descends, which comes before or after his Hold makes him HIDDEN.
fn zeratulInDarkness(darkness_first: bool) !void {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{nerazim});
    try s.activation(.movement, 0);
    const darkness: engine.Command = .{ .use_ability = .{
        .unit = zeratul,
        .owner = .{ .card = 0 },
        .ability = .darkness_descends,
        .targets = &.{},
        .payment = &.{},
    } };
    const hold: engine.Command = .{ .hold = .{ .unit = zeratul } };
    const order: [2]engine.Command =
        if (darkness_first) .{ darkness, hold } else .{ hold, darkness };
    for (order) |sent| try expect((try s.command(0, sent)) == .accepted);

    const ctx = s.ctx(0, .darkness_descends);
    try expiry.endGrants(ctx.exec, engine.Effect.kept_by_round_cleanup);
    try expectEqual(0, s.unitOf(zeratul).effects.len);
    try expect(s.unitOf(zeratul).statuses.hidden);
}

test "HIDDEN from One With the Shadows outlasts Darkness Descends, in either order" {
    try zeratulInDarkness(true);
    try zeratulInDarkness(false);
}
