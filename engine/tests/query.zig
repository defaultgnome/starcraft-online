//! The query exports of engine.wasm, through their JSON boundary.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const geometry_limits = engine.geometry.limits;
const abi = engine.wasm_abi;

const gpa = std.testing.allocator;
const Point = engine.geometry.Point;

/// A marine Unit of two and an enemy marine, a wall between the near marine and the enemy.
const view_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[{"kind":"wall","size":2,"footprint":
    \\[{"x":1000,"y":800},{"x":1100,"y":800},{"x":1100,"y":1200},{"x":1000,"y":1200}]}]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":700,"y":1000},"base":{"circle":{"radius":63}},"damage":0},
    \\{"position":{"x":560,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]},
    \\{"id":2,"owner":1,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":1500,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]}],
    \\"decisions":[]}
;

const Call = *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error![]u8;

/// Calls with `{"view":view,rest}` and looks for `expected` in the result's JSON.
fn expectContains(call: Call, view: []const u8, rest: []const u8, expected: []const u8) !void {
    const input = try std.mem.concat(gpa, u8, &.{ "{\"view\":", view, ",", rest, "}" });
    defer gpa.free(input);
    const buffer = try call(gpa, input);
    defer gpa.free(buffer);
    const json = buffer[abi.result_header_len..];
    std.testing.expect(std.mem.indexOf(u8, json, expected) != null) catch |err| {
        std.debug.print("expected {s} in {s}\n", .{ expected, json });
        return err;
    };
}

fn expectMove(move: []const u8, expected: []const u8) !void {
    const rest = try std.mem.concat(gpa, u8, &.{ "\"move\":", move });
    defer gpa.free(rest);
    try expectContains(abi.checkMoveJson, view_json, rest, expected);
}

test "checkMove takes the default path within the Unit's Speed" {
    // A marine's Speed is 6 inches.
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":1400}}
    , "{\"ok\":{\"problem\":null,\"path\":[{\"x\":700,\"y\":1000},{\"x\":700,\"y\":1400}]," ++
        "\"length\":400}}");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":2000}}
    , "\"problem\":\"no_way\"");
}

test "checkMove judges drawn waypoints, the end and a charge" {
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":1450,"y":1000},"waypoints":[]}
    , "\"problem\":\"end_illegal\"");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":900,"y":1400},"waypoints":[{"x":1050,"y":1000}]}
    , "\"problem\":\"blocked\"");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":1200},"waypoints":[],"distance":199}
    , "\"problem\":\"too_far\"");
    try expectMove(
        \\{"kind":"charge","unit":1,"leader":0,"to":{"x":700,"y":1200},"charge_targets":[2]}
    , "\"problem\":\"target_not_engaged\"");
    try expectMove(
        \\{"kind":"charge","unit":1,"leader":0,"to":{"x":1370,"y":1000},"distance":1200,
        \\"charge_targets":[2]}
    , "\"problem\":null");
}

test "checkMove drops a charged Unit off the battlefield, and leaves unknown targets to Confirm" {
    const engaged =
        \\"unit":1,"leader":0,"to":{"x":1370,"y":1000},"distance":1200
    ;
    const charged = "{\"kind\":\"charge\"," ++ engaged ++ ",\"charge_targets\":[2,99]}";
    try expectMove(charged, "\"problem\":null");
    // Not known here: any enemy may be Engaged.
    try expectMove("{\"kind\":\"charge\"," ++ engaged ++ "}", "\"problem\":null");
    try expectMove("{" ++ engaged ++ "}", "\"problem\":\"end_illegal\"");
}

test "checkMove answers for a Unit in Reserves without judging a path" {
    const units_end = comptime std.mem.indexOf(u8, view_json, "],\n\"decisions\"").?;
    const reserve_json = view_json[0..units_end] ++
        \\,{"id":3,"owner":0,"profile":"marine","deployed":false,"models":[]}],"decisions":[]}
    ;
    try expectContains(abi.checkMoveJson, reserve_json,
        \\"move":{"unit":3,"leader":0,"to":{"x":700,"y":1400},"ability":"blink"}
    , "\"problem\":\"in_reserves\"");
}

test "moveReach shades the cells the Leading Model may end in" {
    // Half an inch round (700, 1000): the Unit's other Model does not stand in the way.
    try expectContains(abi.moveReachJson, view_json,
        \\"reach":{"unit":1,"leader":0,"distance":50}
    , "{\"ok\":{\"first\":{\"x\":650,\"y\":950},\"step\":25,\"columns\":5,\"rows\":5," ++
        "\"cells\":\"..#...###.#####.###...#..\",\"base\":null}}");
}

test "placeFollowers sets the rest of the Unit, or refuses an illegal move" {
    try expectContains(abi.placeFollowersJson, view_json,
        \\"move":{"unit":1,"leader":0,"to":{"x":700,"y":1400}}
    , "{\"ok\":[{\"model\":1,\"at\":{\"x\":560,\"y\":1400},\"in_coherency\":true,\"facing\":0}]}");
    try expectContains(abi.placeFollowersJson, view_json,
        \\"move":{"unit":1,"leader":0,"to":{"x":700,"y":2000}}
    , "{\"failure\":\"That move is not legal.\"}");
}

test "checkFollowers judges hand-placed Followers before Confirm (R-081)" {
    const move = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}}";
    const legal = move ++ ",\"followers\":[{\"x\":560,\"y\":1400}]";
    const kept = "{\"ok\":{\"problem\":null,\"out_of_coherency\":[],\"out_of_priority\":[]}}";
    try expectContains(abi.checkFollowersJson, view_json, legal, kept);
    // A facing for each Follower is judged with them (R-192); a round Base takes any.
    const turned = legal ++ ",\"follower_facings\":[8]";
    try expectContains(abi.checkFollowersJson, view_json, turned, kept);
    const surplus = legal ++ ",\"follower_facings\":[8,8]";
    try expectContains(abi.checkFollowersJson, view_json, surplus, "\"problem\":\"end_illegal\"");
    // On the Leading Model: not a legal end.
    const on_leader = move ++ ",\"followers\":[{\"x\":700,\"y\":1400}]";
    try expectContains(abi.checkFollowersJson, view_json, on_leader, "\"problem\":\"end_illegal\"");
    // A legal end, but too far from the Leading Model to link.
    const apart = move ++ ",\"followers\":[{\"x\":2000,\"y\":1400}]";
    // It is the Model a Confirm that goes ahead anyway would remove (R-201).
    const lonely = "\"problem\":\"not_in_coherency\",\"out_of_coherency\":[1]";
    try expectContains(abi.checkFollowersJson, view_json, apart, lonely);
    // One Follower to place, none given.
    const none = move ++ ",\"followers\":[]";
    try expectContains(abi.checkFollowersJson, view_json, none, "\"problem\":\"end_illegal\"");
    // The Leading Model's own move must be legal.
    const bad = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":2000}}" ++
        ",\"followers\":[{\"x\":560,\"y\":1400}]";
    try expectContains(abi.checkFollowersJson, view_json, bad, "{\"failure\":");
}

test "autoCoherency keeps a Model put In Coherency and moves one that is not" {
    const move = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}},";
    const call = abi.queryJson("autoCoherency");
    const near = move ++ "\"placed\":[{\"model\":1,\"at\":{\"x\":700,\"y\":1550}}]";
    try expectContains(call, view_json, near, "{\"ok\":{\"spots\":[{\"model\":1," ++
        "\"at\":{\"x\":700,\"y\":1550},\"in_coherency\":true,\"facing\":0}]," ++
        "\"in_coherency\":true}}");
    const far = move ++ "\"placed\":[{\"model\":1,\"at\":{\"x\":2000,\"y\":1400}}]";
    try expectContains(call, view_json, far, "{\"ok\":{\"spots\":[{\"model\":1," ++
        "\"at\":{\"x\":560,\"y\":1400},\"in_coherency\":true,\"facing\":0}]," ++
        "\"in_coherency\":true}}");
    const bad = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":2000}},\"placed\":[]";
    try expectContains(call, view_json, bad, "{\"failure\":\"That move is not legal.\"}");
}

test "previewMove snaps an illegal end to the nearest legal one" {
    const call = abi.queryJson("previewMove");
    // Past the Speed of 4 inches.
    const far = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":2000}},\"placed\":[]";
    try expectContains(call, view_json, far, "\"snapped\":{\"x\":700,\"y\":1400}");
    try expectContains(call, view_json, far, "\"check\":{\"problem\":null,");
    // On the wall: back off it.
    const wall = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":1050,\"y\":1000}},\"placed\":[]";
    try expectContains(call, view_json, wall, "\"snapped\":{\"x\":925,\"y\":1000}");
    const legal = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}},\"placed\":[]";
    try expectContains(call, view_json, legal, "\"snapped\":null");
    // A drawn way is judged as drawn.
    const drawn = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1200}," ++
        "\"waypoints\":[],\"distance\":199},\"placed\":[]";
    try expectContains(call, view_json, drawn, "\"snapped\":null");
    // A Charge ends Engaged with its target.
    const charge = "\"move\":{\"kind\":\"charge\",\"unit\":1,\"leader\":0," ++
        "\"to\":{\"x\":1400,\"y\":1300},\"distance\":1200,\"charge_targets\":[2]},\"placed\":[]";
    try expectContains(call, view_json, charge, "\"check\":{\"problem\":null,");
    try expectContains(call, view_json, charge, "\"snapped\":{");
}

test "moveReach with no Leading Model named shades where any Model could lead to" {
    try expectContains(abi.moveReachJson, view_json,
        \\"reach":{"unit":1,"leader":null,"distance":50}
    , "{\"ok\":{\"first\":{\"x\":525,\"y\":950},\"step\":25,\"columns\":10,\"rows\":5," ++
        "\"cells\":\".#.....#..####..###." ++ "####.#########..###..#.....#..\",\"base\":null}}");
}

test "followerReach shades where a Follower may be set In Coherency" {
    const input = "{\"view\":" ++ view_json ++
        ",\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}}," ++
        "\"placed\":[],\"model\":1}";
    const buffer = try abi.queryJson("followerReach")(gpa, input);
    defer gpa.free(buffer);
    const Result = struct { ok: engine.query.Shading };
    const json = buffer[abi.result_header_len..];
    const parsed = try std.json.parseFromSlice(Result, gpa, json, .{});
    defer parsed.deinit();
    const shading = parsed.value.ok;
    // Beside the Leading Model's end; on it; and 4 inches off, past the Coherency distance.
    try std.testing.expectEqual('#', cellAt(shading, 550, 1400));
    try std.testing.expectEqual('.', cellAt(shading, 700, 1400));
    try std.testing.expectEqual(null, cellAt(shading, 1100, 1400));
}

/// Three marines, and a thin wall just east of where the first leads them.
const chain_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[{"kind":"wall","size":2,"footprint":
    \\[{"x":840,"y":1350},{"x":860,"y":1350},{"x":860,"y":1450},{"x":840,"y":1450}]}]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":700,"y":1000},"base":{"circle":{"radius":63}},"damage":0},
    \\{"position":{"x":850,"y":1220},"base":{"circle":{"radius":63}},"damage":0},
    \\{"position":{"x":560,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]}],
    \\"decisions":[]}
;
const chain_move = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}}";

const ShadingResult = struct { ok: engine.query.Shading };

fn chainShading(placed: []const u8) !std.json.Parsed(ShadingResult) {
    const input = try std.mem.concat(gpa, u8, &.{
        "{\"view\":", chain_json, ",", chain_move, ",\"placed\":[", placed, "],\"model\":2}",
    });
    defer gpa.free(input);
    const buffer = try abi.queryJson("followerReach")(gpa, input);
    defer gpa.free(buffer);
    const json = buffer[abi.result_header_len..];
    return std.json.parseFromSlice(ShadingResult, gpa, json, .{ .allocate = .alloc_always });
}

test "followerReach shades a spot linked only through a Follower the engine set" {
    // checkFollowers takes it: the other Follower, where the engine set it, carries the link.
    const set = chain_move ++ ",\"followers\":[{\"x\":850,\"y\":1620},{\"x\":1000,\"y\":1400}]";
    try expectContains(abi.checkFollowersJson, chain_json, set, "\"problem\":null");
    const found = try chainShading("");
    defer found.deinit();
    try std.testing.expectEqual('#', cellAt(found.value.ok, 1000, 1400));
}

test "followerReach counts a Model placed twice once" {
    const one = "{\"model\":1,\"at\":{\"x\":850,\"y\":1620}}";
    const sixty: [60][]const u8 = @splat(one);
    const placed = try std.mem.join(gpa, ",", &sixty);
    defer gpa.free(placed);
    const found = try chainShading(placed);
    defer found.deinit();
    try std.testing.expectEqual('#', cellAt(found.value.ok, 1000, 1400));
}

/// Marines at `starts` on the Standard map (`hollowmere_divide`), whose platform 4 is
/// 500..1700 by 500..1300.
fn hollowmereView(arena: std.mem.Allocator, starts: []const Point) !engine.GameView {
    const map = data.maps[@backingInt(data.MapId.hollowmere_divide)];
    const models = try arena.alloc(engine.Model, starts.len);
    for (models, starts) |*model, at| {
        model.* = .{ .position = at, .base = .{ .circle = .{ .radius = 63 } }, .damage = 0 };
    }
    const units = try arena.alloc(engine.Unit, 1);
    units[0] = .{ .id = 1, .owner = 0, .profile = .marine, .deployed = true, .models = models };
    return .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = try engine.Battlefield.fromMap(arena, map),
        .units = units,
        .decisions = &.{},
    };
}

test "followerReach shades no HIGH GROUND that a Coherency Link cannot reach" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const starts = [_]Point{ .{ .x = 1300, .y = 1600 }, .{ .x = 1150, .y = 1600 } };
    const view = try hollowmereView(arena, &starts);
    const move: engine.query.Move = .{ .unit = 1, .leader = 0, .to = .{ .x = 1300, .y = 1400 } };
    const shading = try engine.query.followerReach(arena, &view, move, &.{}, 1, null);
    // On the platform, within the Coherency distance: the link crosses its solid edge.
    try std.testing.expectEqual('.', cellAt(shading, 1300, 1200));
    try std.testing.expectEqual('#', cellAt(shading, 1150, 1400));
}

test "moveReach shades no HIGH GROUND further by its ramp than the Speed" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const view = try hollowmereView(arena, &.{.{ .x = 1800, .y = 1500 }});
    const shading = try engine.query.moveReach(arena, &view, .{ .unit = 1, .leader = 0 });
    try std.testing.expectEqual('.', cellAt(shading, 1500, 1200));
}

fn cellAt(shading: engine.query.Shading, x: i32, y: i32) ?u8 {
    const step: i32 = @intCast(shading.step);
    const column = @divExact(x - shading.first.x, step);
    const row = @divExact(y - shading.first.y, step);
    if (column < 0 or column >= shading.columns or row < 0 or row >= shading.rows) return null;
    return shading.cells[@intCast(row * @as(i32, @intCast(shading.columns)) + column)];
}

/// A lone Marine and an enemy one 8 inches away, on an open board.
const open_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"assault",
    \\"map":{"width":4400,"height":3000,"terrain":[]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":700,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]},
    \\{"id":2,"owner":1,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":1500,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]}],
    \\"decisions":[]}
;

test "a Charge aimed well short of its target snaps into Base contact (R-218)" {
    const short = "\"move\":{\"kind\":\"charge\",\"unit\":1,\"leader\":0," ++
        "\"to\":{\"x\":900,\"y\":1000},\"distance\":1200,\"charge_targets\":[2]},\"placed\":[]";
    const call = abi.queryJson("previewMove");
    try expectContains(call, open_json, short, "\"snapped\":{\"x\":1375,\"y\":975}");
}

/// Two Marines and an enemy one 8 inches from the first, on an open board.
const pair_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"assault",
    \\"map":{"width":4400,"height":3000,"terrain":[]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":700,"y":1000},"base":{"circle":{"radius":63}},"damage":0},
    \\{"position":{"x":560,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]},
    \\{"id":2,"owner":1,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":1500,"y":1000}, "base":{"circle":{"radius":63}},"damage":0}]}],
    \\"decisions":[]}
;

test "R-218 checkMove and checkFollowers judge a Charge's Base contact" {
    const charge = "\"kind\":\"charge\",\"unit\":1,\"leader\":0,\"distance\":1200," ++
        "\"charge_targets\":[2]";
    // Engagement Range only, though contact (1374) is in reach.
    const engaged = "\"move\":{" ++ charge ++ ",\"to\":{\"x\":1350,\"y\":1000}}";
    try expectContains(abi.checkMoveJson, pair_json, engaged, "\"problem\":\"not_base_to_base\"");
    const touching = "\"move\":{" ++ charge ++ ",\"to\":{\"x\":1375,\"y\":975}}";
    try expectContains(abi.checkMoveJson, pair_json, touching, "\"problem\":null");
    // The Follower could stand in Engagement Range, or touching the enemy.
    const behind = touching ++ ",\"followers\":[{\"x\":1200,\"y\":975}]";
    const farther =
        "\"problem\":\"charge_priority\",\"out_of_coherency\":[],\"out_of_priority\":[1]";
    try expectContains(abi.checkFollowersJson, pair_json, behind, farther);
    const beside = touching ++ ",\"followers\":[{\"x\":1500,\"y\":1127}]";
    try expectContains(abi.checkFollowersJson, pair_json, beside, "\"problem\":null");
}

test "a move is snapped no farther than 30 inches, however far it may go" {
    // Off the board's edge, 37 inches away, with a distance of 81.
    const far = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":4400,\"y\":1000}," ++
        "\"distance\":8192},\"placed\":[]";
    const call = abi.queryJson("previewMove");
    // The enemy stands on the straight line: the way round it ends at x 3675, short of 3700.
    try expectContains(call, open_json, far, "\"snapped\":{\"x\":3675,\"y\":1000}");
}

test "visibleModels lists what each observer sees" {
    // The wall hides the enemy from both marines of Unit 1, which see each other.
    try expectContains(abi.visibleModelsJson, view_json,
        \\"a":1,"b":2
    , "{\"ok\":[[],[]]}");
    try expectContains(abi.visibleModelsJson, view_json,
        \\"a":1,"b":1
    , "{\"ok\":[[0,1],[0,1]]}");
}

test "measure gives the closest Models of two Units" {
    try expectContains(abi.measureJson, view_json,
        \\"a":1,"b":2
    , "{\"ok\":{\"distance\":674,\"model_a\":0,\"model_b\":0,\"engaged\":false}}");
}

/// `view_json` with every `from` replaced is refused with `failure`.
fn expectRefused(from: []const u8, to: []const u8, failure: []const u8) !void {
    const view = try std.mem.replaceOwned(u8, gpa, view_json, from, to);
    defer gpa.free(view);
    try std.testing.expect(!std.mem.eql(u8, view, view_json));
    try expectContains(abi.measureJson, view, "\"a\":1,\"b\":2", failure);
}

test "queries refuse a view the geometry would assert on" {
    try expectRefused("\"width\":4400", "\"width\":100000", "The battlefield is not valid.");
    try expectRefused(
        "{\"x\":1000,\"y\":800}",
        "{\"x\":2000000000,\"y\":800}",
        "The battlefield is not valid.",
    );
    try expectRefused("\"x\":700,", "\"x\":-2147483648,", "That is outside the battlefield.");
    try expectRefused("\"radius\":63", "\"radius\":0", "A Base size is not valid.");
    try expectRefused("\"radius\":63", "\"radius\":301", "A Base size is not valid.");
    try expectRefused(
        "560,\"y\":1000},\"base\":{\"circle\":{\"radius\":63",
        "560,\"y\":1000},\"base\":{\"circle\":{\"radius\":49",
        "A Base size is not valid.",
    );
    try expectRefused("\"id\":2", "\"id\":1", "Two Units have the same id.");
    try expectRefused("\"deployed\":true", "\"deployed\":false", "not on the battlefield.");
}

/// `item` `count` times, comma-separated.
fn repeated(arena: std.mem.Allocator, item: []const u8, count: usize) ![]const u8 {
    const items = try arena.alloc([]const u8, count);
    @memset(items, item);
    return std.mem.join(arena, ",", items);
}

test "queries refuse too many Models or waypoints" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const model = "{\"position\":{\"x\":560,\"y\":1000},\"base\":{\"circle\":{\"radius\":63}}," ++
        "\"damage\":0}";
    try expectRefused(model, try repeated(arena, model, 32), "There are too many Models.");
    const too_many = try std.mem.concat(arena, u8, &.{
        "{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400},\"waypoints\":[",
        try repeated(arena, "{\"x\":700,\"y\":1100}", geometry_limits.waypoint_count_max + 1),
        "]}",
    });
    try expectMove(too_many, "That move has too many waypoints.");
}

test "queries refuse a request out of bounds" {
    try expectMove(
        \\{"unit":9,"leader":0,"to":{"x":1,"y":1}}
    , "There is no such Unit.");
    try expectMove(
        \\{"unit":1,"leader":2,"to":{"x":1,"y":1}}
    , "There is no such Model.");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":-1,"y":1}}
    , "outside the battlefield.");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":1400},"waypoints":[{"x":99999999,"y":1}]}
    , "outside the battlefield.");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":1400},"distance":8193}
    , "That distance is too long to check.");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":700,"y":1400},"distance":8192}
    , "\"problem\":null");
    try expectMove(
        \\{"kind":"charge","unit":1,"leader":0,"to":{"x":700,"y":1400},"charge_targets":[1]}
    , "A charge needs enemy Units");
    try expectContains(abi.moveReachJson, view_json,
        \\"reach":{"unit":1,"leader":0,"distance":3001}
    , "That distance is too long to check.");
}

test "queries accept requests at their limits" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const eight = try std.mem.concat(arena, u8, &.{
        "{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400},\"waypoints\":[",
        try repeated(arena, "{\"x\":700,\"y\":1100}", 8),
        "]}",
    });
    try expectMove(eight, "\"problem\":null");
    try expectContains(abi.moveReachJson, view_json,
        \\"reach":{"unit":1,"leader":0,"distance":3000}
    , "{\"ok\":{");
}

test "placeFollowers takes a follower whose offset leaves the largest battlefield" {
    const view =
        \\{"rules_version":"v2026_12","round":1,"phase":"movement",
        \\"map":{"width":8192,"height":8192,"terrain":[]},
        \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
        \\{"position":{"x":100,"y":100},"base":{"circle":{"radius":63}},"damage":0},
        \\{"position":{"x":8100,"y":100},"base":{"circle":{"radius":63}},"damage":0}]}],
        \\"decisions":[]}
    ;
    // The follower's target is x = 16100, beyond any coordinate the geometry takes.
    try expectContains(abi.placeFollowersJson, view,
        \\"move":{"unit":1,"leader":0,"to":{"x":8100,"y":100},"distance":8192}
    , "{\"ok\":[{\"model\":1,");
}

test "input the engine cannot read gets one message" {
    const failure = "{\"failure\":\"The engine could not read that input.\"}";
    try expectContains(abi.measureJson, view_json, "\"a\":1,\"b\":70000", failure);
    try expectContains(abi.measureJson, view_json, "\"a\":1", failure);
}

test "chargeOptions lists enemy ground Units, and none after a Disengage" {
    const none_chosen = "\"unit\":1,\"targets\":[]";
    const option = "{\"ok\":[{\"unit\":2,\"needs\":[4,5]}]}";
    try expectContains(abi.chargeOptionsJson, view_json, none_chosen, option);
    const penalised = try std.mem.replaceOwned(
        u8,
        gpa,
        view_json,
        "\"id\":1,",
        "\"id\":1,\"disengage_penalty\":true,",
    );
    defer gpa.free(penalised);
    try expectContains(abi.chargeOptionsJson, penalised, none_chosen, "{\"ok\":[]}");
    const unknown = "\"unit\":9,\"targets\":[]";
    try expectContains(abi.chargeOptionsJson, view_json, unknown, "There is no such Unit.");
    const stale = "\"unit\":1,\"targets\":[2,2]";
    try expectContains(abi.chargeOptionsJson, view_json, stale, "There is no such Unit.");
}

test "unitWeapons lists the Unit's weapons by loadout slot" {
    try expectContains(abi.unitWeaponsJson, view_json, "\"unit\":1",
        \\{"ok":[{"weapon":"c_14_rifle","upgrade":null,"models":2,"flamer_models":0,"usable":true}
    );
    try expectContains(abi.unitWeaponsJson, view_json, "\"unit\":9", "There is no such Unit.");
}

test "a Unit owned by no player is refused before anything reads that player's cards" {
    const stranger = try std.mem.replaceOwned(u8, gpa, view_json, "\"owner\":0", "\"owner\":2");
    defer gpa.free(stranger);
    const refused = "There is no such player.";
    // Each of these asks for the Unit's Speed.
    try expectContains(abi.chargeOptionsJson, stranger, "\"unit\":1,\"targets\":[]", refused);
    const move =
        \\"move":{"unit":1,"leader":0,"to":{"x":700,"y":1200}}
    ;
    try expectContains(abi.checkMoveJson, stranger, move, refused);
    try expectContains(abi.placeFollowersJson, stranger, move, refused);
    const reach =
        \\"reach":{"unit":1,"leader":0}
    ;
    try expectContains(abi.moveReachJson, stranger, reach, refused);
}

test "markerControl, availableSupply and validTargets check what they are asked" {
    const control = "{\"ok\":{\"controller\":null,\"supply\":[0,0]}}";
    try expectContains(abi.markerControlJson, view_json, "\"marker\":0", control);
    try expectContains(abi.markerControlJson, view_json, "\"marker\":5", "no such Mission Marker");
    try expectContains(abi.availableSupplyJson, view_json, "\"player\":1", "{\"ok\":null}");
    try expectContains(abi.availableSupplyJson, view_json, "\"player\":2", "no such player");
    const weapon = "\"unit\":1,\"weapon\":0";
    try expectContains(abi.validTargetsJson, view_json, weapon, "{\"ok\":[]}");
    const unknown = "\"unit\":9,\"weapon\":0";
    try expectContains(abi.validTargetsJson, view_json, unknown, "There is no such Unit.");
    // A marine's card prints fewer than 200 weapons.
    const unprinted = "\"unit\":1,\"weapon\":200";
    try expectContains(abi.validTargetsJson, view_json, unprinted, "There is no such weapon.");
}

test "usableAbilities and eligibleReactions check what they are asked" {
    try expectContains(abi.usableAbilitiesJson, view_json, "\"unit\":1", "{\"ok\":[]}");
    try expectContains(abi.usableAbilitiesJson, view_json, "\"unit\":9", "no such Unit");
    const charge =
        \\"player":1,"trigger":{"charge_declared":{"unit":1,"targets":[2]}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, charge, "{\"ok\":[]}");
    const nobody =
        \\"player":2,"trigger":{"unspecified":{}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, nobody, "no such player");
    const stranger =
        \\"player":1,"trigger":{"charge_declared":{"unit":9,"targets":[]}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, stranger, "no such Unit");
    const unarmed =
        \\"player":1,"trigger":{"attack_declared":{"unit":1,"weapon":"glaive_cannon","target":2}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, unarmed, "no such weapon");
    // The Specialist that had it may have been removed since the attack was declared.
    const lost =
        \\"player":1,"trigger":{"attack_declared":{"unit":1,"weapon":"agg_12","target":2}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, lost, "{\"ok\":[]}");
    const late =
        \\"player":1,"trigger":{"round_ending":{"round":99}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, late, "no such round");
    const nowhere =
        \\"player":1,"trigger":{"model_destroyed":{"unit":1,"position":{"x":-9000,"y":0}}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, nowhere, "outside the battlefield");
}

test "eligibleReactions refuses what an ability's trigger names and the view lacks" {
    const resolved =
        \\"player":1,"trigger":{"attack_resolved":{"unit":1,"weapon":"glaive_cannon","target":2,
        \\"damage_dealt":1,"supply_reduced":0,"destroyed":false}}
    ;
    try expectContains(abi.eligibleReactionsJson, view_json, resolved, "no such weapon");
    const cases = [_]struct { []const u8, []const u8 }{
        .{
            \\{"ability_cost":{"player":2,"unit":1,"ability":"stimpack","from_card":false}}
            ,
            "no such player",
        },
        .{
            \\{"supply_reduced":{"unit":1,"owner":2,"amount":1,"stood":[]}}
            ,
            "no such player",
        },
        .{
            \\{"entered_battlefield":{"unit":1,"via":{"entry_unit":{"unit":9,
            \\"enabler":{"unit":1}}}}}
            ,
            "no such Unit",
        },
        .{
            \\{"entered_battlefield":{"unit":1,"via":{"place_from_entry_edge":{
            \\"enabler":{"unit":9}}}}}
            ,
            "no such Unit",
        },
        .{
            \\{"entered_battlefield":{"unit":1,"via":{"place_from_entry_edge":{
            \\"enabler":{"card":99}}}}}
            ,
            "no such card",
        },
        .{
            \\{"entered_battlefield":{"unit":1,"via":{"faction_indicator":{"token":9}}}}
            ,
            "no such token",
        },
        .{
            \\{"entered_battlefield":{"unit":1,"via":{"table_edge":{
            \\"edge":{"side":"top","from":5,"to":5},"enabler":{"unit":1}}}}}
            ,
            "not a stretch of table edge",
        },
    };
    for (cases) |case| {
        const asked = try std.mem.concat(gpa, u8, &.{ "\"player\":1,\"trigger\":", case[0] });
        defer gpa.free(asked);
        try expectContains(abi.eligibleReactionsJson, view_json, asked, case[1]);
    }
}

// A fixed value, so a change to the hash or to the view's JSON shows. Only the native build of
// the export is tested; no test runs `engine.wasm`.
test "hashView is sixteen hex digits" {
    const input = try std.mem.concat(gpa, u8, &.{ "{\"view\":", view_json, "}" });
    defer gpa.free(input);
    const buffer = try abi.hashViewJson(gpa, input);
    defer gpa.free(buffer);
    const json = buffer[abi.result_header_len..];
    try std.testing.expectEqualStrings("{\"ok\":\"5d9821b580fce4d0\"}", json);
}

fn expectAbility(ability: []const u8, to: []const u8, expected: []const u8) !void {
    const move = try std.fmt.allocPrint(
        gpa,
        "{{\"unit\":1,\"leader\":0,\"to\":{s},\"ability\":\"{s}\"}}",
        .{ to, ability },
    );
    defer gpa.free(move);
    try expectMove(move, expected);
}

test "checkMove judges an ability's path by the ability's own rule" {
    // Leg Enhancements is a 2 inch move: 1.5 inches is legal, 3 is further than it allows.
    try expectAbility("leg_enhancements", "{\"x\":700,\"y\":1150}", "\"problem\":null");
    try expectAbility("leg_enhancements", "{\"x\":700,\"y\":1300}", "\"problem\":\"no_way\"");
    // Blink crosses the wall that a plain Move cannot go round in 6 inches.
    try expectAbility("blink", "{\"x\":1250,\"y\":1000}", "{\"ok\":{\"problem\":null," ++
        "\"path\":[{\"x\":700,\"y\":1000},{\"x\":1250,\"y\":1000}],\"length\":550}}");
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":1250,"y":1000}}
    , "\"problem\":\"no_way\"");
    try expectAbility("blink", "{\"x\":700,\"y\":1900}", "\"problem\":\"too_far\"");
    // A path the ability does not read, and a MORPH set off Base contact.
    try expectAbility("scanner_sweep", "{\"x\":700,\"y\":1100}", "\"problem\":\"end_illegal\"");
    try expectAbility("ravager_morph", "{\"x\":700,\"y\":1500}", "\"problem\":\"end_illegal\"");
}

test "previewMove snaps a Blink past its 6 inches to the nearest spot within them" {
    const far = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1900}," ++
        "\"ability\":\"blink\"},\"placed\":[]";
    const call = abi.queryJson("previewMove");
    try expectContains(call, view_json, far, "\"snapped\":{\"x\":700,\"y\":1600}");
    try expectContains(call, view_json, far, "\"check\":{\"problem\":null,");
}

test "previewMove says the reach: the Speed, or the distance of an ability's move" {
    const move = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1100}";
    const speed = move ++ "},\"placed\":[]";
    try expectContains(abi.queryJson("previewMove"), view_json, speed, "\"reach\":400");
    const leg = move ++ ",\"ability\":\"leg_enhancements\"},\"placed\":[]";
    try expectContains(abi.queryJson("previewMove"), view_json, leg, "\"reach\":200");
    const blink = move ++ ",\"ability\":\"blink\"},\"placed\":[]";
    try expectContains(abi.queryJson("previewMove"), view_json, blink, "\"reach\":null");
}

test "checkMove lets only a PLACE without keep-out engage, and only in Assault" {
    const assault = try std.mem.replaceOwned(u8, gpa, view_json, "\"movement\"", "\"assault\"");
    defer gpa.free(assault);
    const warp_in = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":1300,\"y\":1000}," ++
        "\"ability\":\"warp_in\"}";
    try expectContains(abi.checkMoveJson, view_json, warp_in, "\"problem\":\"end_illegal\"");
    try expectContains(abi.checkMoveJson, assault, warp_in, "\"problem\":null");
    const blink = "\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":1300,\"y\":1000}," ++
        "\"ability\":\"blink\"}";
    try expectContains(abi.checkMoveJson, assault, blink, "\"problem\":\"end_illegal\"");
}

test "an ability's path takes no charge, and sets the other Models around its end" {
    try expectMove(
        \\{"unit":1,"leader":0,"to":{"x":1250,"y":1000},"ability":"blink","charge_targets":[2]}
    , "A charge needs enemy Units");
    try expectContains(abi.placeFollowersJson, view_json,
        \\"move":{"unit":1,"leader":0,"to":{"x":1250,"y":1000},"ability":"blink"}
    , "{\"ok\":[{\"model\":1,");
}

fn reachShading(reach: []const u8) !std.json.Parsed(ShadingResult) {
    const input = "{\"view\":" ++ view_json ++ ",\"reach\":{";
    const whole = try std.mem.concat(gpa, u8, &.{ input, reach, "}}" });
    defer gpa.free(whole);
    const buffer = try abi.moveReachJson(gpa, whole);
    defer gpa.free(buffer);
    const json = buffer[abi.result_header_len..];
    return std.json.parseFromSlice(ShadingResult, gpa, json, .{ .allocate = .alloc_always });
}

test "moveReach shades an ability's move as far as the ability says" {
    const found = try reachShading("\"unit\":1,\"leader\":0,\"ability\":\"go_go_go\"");
    defer found.deinit();
    // Go! Go! Go! is 2 inches; a Marine's Speed goes further.
    try std.testing.expectEqual('#', cellAt(found.value.ok, 700, 1200));
    try std.testing.expectEqual('.', cellAt(found.value.ok, 850, 1150));
}

test "moveReach shades a PLACE wherever it may set the Leading Model, past a wall" {
    const found = try reachShading("\"unit\":1,\"leader\":0,\"ability\":\"blink\"");
    defer found.deinit();
    // Behind the wall, which a Move cannot walk round in range; and past Blink's 6 inches.
    try std.testing.expectEqual('#', cellAt(found.value.ok, 1250, 1000));
    try std.testing.expectEqual('.', cellAt(found.value.ok, 1150, 1450));
}

test "moveReach shades a MORPH's ring of Base contact, not the Unit's own spot" {
    const found = try reachShading("\"unit\":1,\"leader\":0,\"ability\":\"ravager_morph\"");
    defer found.deinit();
    try std.testing.expect(std.mem.indexOfScalar(u8, found.value.ok.cells, '#') != null);
    try std.testing.expectEqual('.', cellAt(found.value.ok, 700, 1000));
}

test "usableAbilities says which paths can be shaded" {
    const stalker = try std.mem.replaceOwned(u8, gpa, view_json, "\"marine\"", "\"stalker\"");
    defer gpa.free(stalker);
    const players = "\"players\":[{\"cards\":[{\"card\":{\"faction\":\"daelaam\"}," ++
        "\"exhausted\":false}]},{}],\"decisions\":[]";
    const view = try std.mem.replaceOwned(u8, gpa, stalker, "\"decisions\":[]", players);
    defer gpa.free(view);
    try expectContains(abi.usableAbilitiesJson, view, "\"unit\":1", "\"shaded\":true");
}

test "usableAbilities names the Unit an arrival creates" {
    const corpser = try std.mem.replaceOwned(u8, gpa, view_json, "\"marine\"", "\"corpser\"");
    defer gpa.free(corpser);
    const cards = "\"players\":[{\"cards\":[{\"card\":{\"faction\":\"zerg_swarm\"}," ++
        "\"exhausted\":false},{\"card\":{\"tactical\":\"lair\"},\"exhausted\":false}]},{}]," ++
        "\"decisions\":[]";
    const view = try std.mem.replaceOwned(u8, gpa, corpser, "\"decisions\":[]", cards);
    defer gpa.free(view);
    try expectContains(
        abi.usableAbilitiesJson,
        view,
        "\"unit\":1",
        "\"arrives\":{\"profile\":\"roachling\",\"models\":3}",
    );
}

test "deployReach and previewMove of a Deploy cross the JSON boundary" {
    const units_end = comptime std.mem.indexOf(u8, view_json, "],\n\"decisions\"").?;
    const reserve_json = view_json[0..units_end] ++
        \\,{"id":3,"owner":0,"profile":"marine","deployed":false,"models":[
        \\{"position":{"x":0,"y":0},"base":{"circle":{"radius":63}},"damage":0}]}],"decisions":[]}
    ;
    try expectContains(abi.queryJson("deployReach"), reserve_json,
        \\"reach":{"unit":3,"via":{"entry_edge":{}}}
    , "\"ok\":{\"first\"");
    try expectContains(abi.queryJson("previewMove"), reserve_json,
        \\"move":{"unit":3,"leader":0,"to":{"x":700,"y":200}},"placed":[],
        \\"deploy":{"via":{"entry_edge":{}},"from":null}
    , "\"ok\":");
}

fn shadingOf(comptime name: []const u8, rest: []const u8) !std.json.Parsed(ShadingResult) {
    return shadingIn(view_json, name, rest);
}

fn shadingIn(
    view: []const u8,
    comptime name: []const u8,
    rest: []const u8,
) !std.json.Parsed(ShadingResult) {
    const input = try std.mem.concat(gpa, u8, &.{ "{\"view\":", view, ",", rest, "}" });
    defer gpa.free(input);
    const buffer = try abi.queryJson(name)(gpa, input);
    defer gpa.free(buffer);
    const json = buffer[abi.result_header_len..];
    return std.json.parseFromSlice(ShadingResult, gpa, json, .{ .allocate = .alloc_always });
}

test "moveReach for a Charge shades only the cells that Engage every declared target" {
    const charging = try shadingOf("moveReach",
        \\"reach":{"unit":1,"leader":0,"distance":1200,"charge_targets":[2]}
    );
    defer charging.deinit();
    // Base contact is within the 12 inches: the cells within Engagement Range only are not shaded.
    try std.testing.expectEqual('#', cellAt(charging.value.ok, 1375, 975));
    try std.testing.expectEqual('.', cellAt(charging.value.ok, 1350, 1000));
    try std.testing.expectEqual('.', cellAt(charging.value.ok, 700, 1400));
    const plain = try shadingOf("moveReach",
        \\"reach":{"unit":1,"leader":0,"distance":1200}
    );
    defer plain.deinit();
    try std.testing.expectEqual('#', cellAt(plain.value.ok, 700, 1400));
}

test "moveReach for a Charge shades Engagement Range cells when contact is out of reach (R-218)" {
    // Contact is 674 away on the open board; the roll gives 650.
    const short = try shadingIn(open_json, "moveReach",
        \\"reach":{"unit":1,"leader":0,"distance":650,"charge_targets":[2]}
    );
    defer short.deinit();
    try std.testing.expectEqual('#', cellAt(short.value.ok, 1350, 1000));
    // Contact is past the end of the grid, which reaches no farther than the roll.
    try std.testing.expectEqual(null, cellAt(short.value.ok, 1375, 975));
}

test "moveReach refuses a Charge target that is not an enemy Unit" {
    for ([_][]const u8{ "2,2", "1" }) |target| {
        const rest = try std.mem.concat(gpa, u8, &.{
            "\"reach\":{\"unit\":1,\"leader\":0,\"distance\":1200,\"charge_targets\":[",
            target,
            "]}",
        });
        defer gpa.free(rest);
        try expectContains(abi.moveReachJson, view_json, rest, "{\"failure\":");
    }
}

test "followerReach for a Charge shades Base-to-Base spots while there are some" {
    const rest =
        \\"move":{"kind":"charge","unit":1,"leader":0,"to":{"x":1375,"y":975},
        \\"distance":1200,"charge_targets":[2]},"placed":[],"model":1
    ;
    const found = try shadingOf("followerReach", rest);
    defer found.deinit();
    const shading = found.value.ok;
    var shaded: u32 = 0;
    for (shading.cells, 0..) |cell, index| {
        if (cell != '#') continue;
        shaded += 1;
        const column: i32 = @intCast(index % shading.columns);
        const row: i32 = @intCast(index / shading.columns);
        const at: Point = .{
            .x = shading.first.x + column * @as(i32, @intCast(shading.step)),
            .y = shading.first.y + row * @as(i32, @intCast(shading.step)),
        };
        // Contact with the enemy at (1500, 1000) is 126 away, within half a cell.
        const distance = engine.geometry.int_math.lengthFloor(at, .{ .x = 1500, .y = 1000 });
        try std.testing.expect(distance >= 126 - 13 and distance <= 126 + 13);
    }
    try std.testing.expect(shaded > 0);
}
