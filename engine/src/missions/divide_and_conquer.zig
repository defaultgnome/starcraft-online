//! Divide and Conquer: 1 VP for each quarter of the battlefield with more of a player's Supply
//! wholly in it, and 2 VP for Mission Marker 5.

const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const marker_control = @import("../rules/marker_control.zig");
const objectiveSupply = @import("../rules/supply.zig").objectiveSupply;
const missions = @import("../missions.zig");
const Mission = missions.Mission;
const Reader = @import("../abilities/reader.zig").Reader;
const circleOf = @import("../abilities/reader.zig").circleOf;
const Unit = @import("../unit.zig").Unit;

const quarter_count = 4;
const quarter_victory_points = 1;
const centre_marker = 4;
const centre_marker_victory_points = 2;
/// What controlling a Mission Marker adds to a Unit's Supply here.
const holder_supply_bonus = 1;

pub const mission: Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    _ = round;
    const board = reader.loadBoard();
    var supply: [quarter_count][ids.player_count]u16 = @splat(@splat(0));
    for (reader.view.units) |*unit| {
        if (unit.owner >= ids.player_count or !unit.onBattlefield()) continue;
        const quarter = quarterOf(reader, unit) orelse continue;
        const held: u8 = if (controlsMarker(reader, board, unit)) holder_supply_bonus else 0;
        supply[quarter][unit.owner] +|= objectiveSupply(reader, unit.id, held);
    }
    var points: missions.Points = .{};
    for (supply) |held| {
        if (held[player] > held[1 - player]) points.other += quarter_victory_points;
    }
    const marker = reader.view.markers[centre_marker];
    if (marker.on_battlefield and marker.controller == player) {
        points.markers[centre_marker] = centre_marker_victory_points;
    }
    return points;
}

/// R-072: the quarter every Base of the Unit is wholly in, if there is one. A Base touching a
/// centre line from one side is still wholly in that side.
fn quarterOf(reader: *const Reader, unit: *const Unit) ?usize {
    const half_x = @divTrunc(reader.view.map.width, 2);
    const half_y = @divTrunc(reader.view.map.height, 2);
    var found: ?usize = null;
    for (unit.models) |model| {
        const circle = circleOf(model);
        const column = side(circle.centre.x, circle.radius, half_x) orelse return null;
        const row = side(circle.centre.y, circle.radius, half_y) orelse return null;
        const quarter = row * 2 + column;
        if (found != null and found != quarter) return null;
        found = quarter;
    }
    return found;
}

fn side(centre: i32, radius: i32, line: i32) ?usize {
    if (centre + radius <= line) return 0;
    if (centre - radius >= line) return 1;
    return null;
}

/// The Unit contests a Marker its player Controls.
fn controlsMarker(reader: *const Reader, board: *const geometry.Board, unit: *const Unit) bool {
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield or marker.controller != unit.owner) continue;
        if (marker_control.contestsMarker(reader, board, unit, marker.position)) return true;
    }
    return false;
}
