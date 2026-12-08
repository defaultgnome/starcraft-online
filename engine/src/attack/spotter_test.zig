//! Coordinated Strike: Range, sight and casualties are measured from the spotter. White-box: it
//! builds the Attack's casualty spec by hand.

const std = @import("std");
const ranged_attack = @import("../actions/ranged_attack.zig");
const sequence = @import("sequence.zig");
const targeting = @import("targeting.zig");
const Attack = @import("../command.zig").Command.Attack;
const Battlefield = @import("../battlefield.zig").Battlefield;
const Event = @import("../event.zig").Event;
const GameScenario = @import("../GameScenario.zig");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const table: Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const shock_cannon = 1;

test "R-058 Coordinated Strike: Range, sight and casualties are measured from the spotter" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(200, 1000)} });
    const spotters = try s.put(0, .marine, .{ .at = &.{ at(100, 2000), at(2800, 1000) } });
    const target = try s.put(1, .marauder, .{ .at = &.{at(3600, 1000)} });
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try s.activation(.assault, 0);
    const spotter: Event.ModelRef = .{ .unit = spotters, .model = 1 };
    const reader = s.reader();
    const unmarked = try targeting.checkTarget(&reader, tank, shock_cannon, target, spotter);
    try expectEqual(.target_illegal, unmarked);
    try s.apply(.{ .effect_added = .{ .unit = spotters, .effect = .{
        .source = .coordinated_strike,
        .from_unit = tank,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    const unspotted = try targeting.checkTarget(&reader, tank, shock_cannon, target, null);
    try expectEqual(.target_out_of_range, unspotted);
    const aimed = try targeting.aim(&reader, tank, shock_cannon, target, spotter);
    try expect(std.meta.eql(aimed.aimed.acting_models[0], spotter));
    try expectEqual(1, aimed.aimed.acting_models.len);
    // Casualties are seen from the spotter alone, not from the tank.
    const attack: Attack = .{
        .unit = tank,
        .weapon = shock_cannon,
        .target = target,
        .spotter = spotter,
    };
    const resolution: sequence.AttackResolution = .{
        .spec = ranged_attack.specOf(attack, "Shock Cannon", aimed.aimed),
    };
    const removal = (try sequence.casualtySpec(&reader, &resolution)).?;
    try expectEqual(1, removal.rule.visible_to.len);
    try expect(std.meta.eql(removal.rule.visible_to[0], spotter));
    // The other Model of the spotting Unit is too far from the target.
    const other: Event.ModelRef = .{ .unit = spotters, .model = 0 };
    const away = try targeting.checkTarget(&reader, tank, shock_cannon, target, other);
    try expectEqual(.target_out_of_range, away);
    const absent: Event.ModelRef = .{ .unit = spotters, .model = 9 };
    const none = try targeting.checkTarget(&reader, tank, shock_cannon, target, absent);
    try expectEqual(.target_illegal, none);
}
