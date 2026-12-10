//! Game tests: the data's own non-round Bases, a Hydralisk's oval (R-193) and a Raven's cross
//! (R-194), through `step`.

const std = @import("std");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const geometry = engine.geometry;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// A Marauder's Base radius, from its 50 mm.
const marauder_radius = 98;
/// A Marine's, from its 32 mm.
const marine_radius = 63;

fn modelOf(s: *const GameScenario, unit: engine.UnitId) engine.Model {
    return s.unitOf(unit).models[0];
}

fn placed(model: engine.Model) geometry.Circle {
    return model.base.at(model.position, model.facing);
}

test "a Hydralisk Unit moves with its Bases lengthwise and its Models end in Coherency" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    const hydralisk = try s.put(0, .hydralisk, .{ .at = &.{ at(1000, 1000), at(1000, 1300) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, .{ .move = .{ .unit = hydralisk, .to = at(1400, 1000) } });
    try expect(result == .accepted);
    try expectEqual(at(1400, 1000), modelOf(&s, hydralisk).position);
    for (s.unitOf(hydralisk).models) |model| try expectEqual(0, model.facing);
    // Both Models moved together: the Follower keeps its place beside the Leading Model.
    try expectEqual(at(1400, 1300), s.unitOf(hydralisk).models[1].position);
}

test "a Hydralisk goes through a gap its width fits but its length would not" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    // Two friendly Marines either side of the line, 178 apart edge to edge: wider than the
    // oval's 158, far narrower than its 394 length.
    const gap = 2 * 79 + 20;
    const hydralisk = try s.put(0, .hydralisk, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .marine, .{ .at = &.{
        at(1500, 1000 - marine_radius - gap / 2),
        at(1500, 1000 + marine_radius + gap / 2),
    } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    // A Move keeps half the width of its path, so the oval goes through lengthwise.
    const through = try s.command(0, .{ .move = .{ .unit = hydralisk, .to = at(1750, 1000) } });
    try expect(through == .accepted);
    // Control: the same gap, 20 narrower than the oval's width, is refused.
    var narrow = GameScenario.init(table);
    defer narrow.deinit();
    narrow.dataBaseSizes();
    const other = try narrow.put(0, .hydralisk, .{ .at = &.{at(1000, 1000)} });
    _ = try narrow.put(0, .marine, .{ .at = &.{
        at(1500, 1000 - marine_radius - (2 * 79 - 20) / 2),
        at(1500, 1000 + marine_radius + (2 * 79 - 20) / 2),
    } });
    _ = try narrow.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    try narrow.decide(.{ .activation = .{ .player = 0 } });
    const blocked = try narrow.command(0, .{ .move = .{ .unit = other, .to = at(1750, 1000) } });
    try expect(blocked == .rejected);
}

test "a Hydralisk Charge ends in Base contact with the target by its tip" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try s.phase(1, .assault);
    const hydralisk = try s.put(0, .hydralisk, .{ .at = &.{ at(1000, 1000), at(500, 1000) } });
    // The Marauder is placed so the Hydralisk's tip (reach 197) just touches it.
    const marauder = try s.put(1, .marauder, .{ .at = &.{at(2000, 1000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.forceDice(&.{6});
    // The distance is the card's Speed (2 Models: 4") plus the die (6): 10 inches.
    _ = (try s.command(0, .{ .declare_charge = .{
        .unit = hydralisk,
        .targets = &.{marauder},
    } })).accepted;
    try expectEqual(1000, s.view().decisionTop().?.charge_move.distance);
    const to = at(2000 - marauder_radius - 197 - 1, 1000);
    const result = try s.command(0, .{ .charge_move = .{ .to = to } });
    try expect(result == .accepted);
    const lead = placed(modelOf(&s, hydralisk));
    const target = placed(modelOf(&s, marauder));
    try expectEqual(to, lead.centre);
    try expect(!geometry.circlesOverlap(lead, target));
    try expect(geometry.inBaseContact(lead, target));
}

test "a Raven flies over a Model and ends beside one in the notch of its arms" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    // The first Marine lies under the way; the second sits diagonally off the end, 68 from both
    // arms' axes: clear of them (63 + 4 = 67) though well inside the Raven's 197 reach.
    _ = try s.put(0, .marine, .{ .at = &.{at(1300, 1000)} });
    const end = at(1600, 1000);
    const beside = try s.put(0, .marine, .{ .at = &.{at(end.x + 68, end.y + 68)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, .{ .move = .{ .unit = raven, .to = end } });
    try expect(result == .accepted);
    const cross = placed(modelOf(&s, raven));
    try expect(cross.cross);
    try expect(!geometry.circlesOverlap(cross, placed(modelOf(&s, beside))));
}

test "a Raven cannot end with an arm over another Model's Base" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    const end = at(1600, 1000);
    // 66 from both arms' axes: 63 + 4 = 67 reaches over the arm.
    _ = try s.put(0, .marine, .{ .at = &.{at(end.x + 66, end.y + 66)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, .{ .move = .{ .unit = raven, .to = end } });
    try expectEqual(engine.Rejection.end_illegal, result.rejected);
}
