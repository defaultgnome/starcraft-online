//! Frontlines: 1 VP a Controlled Marker, 2 more for one taken from the Opponent this Round.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) u16 {
    if (round < missions.marker_scoring_round_min) return 0;
    var total: u16 = 0;
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield or marker.controller != player) continue;
        total += 1;
        if (marker.controller_round_start == 1 - player) total += 2;
    }
    return total;
}
