//! Hold Position: 2 VP for a Controlled Marker of the Opponent's colour, 1 for any other.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) u16 {
    if (round < missions.marker_scoring_round_min) return 0;
    const theirs = reader.view.players[1 - player].colour;
    var total: u16 = 0;
    for (reader.view.markers, 0..) |marker, index| {
        if (!marker.on_battlefield or marker.controller != player) continue;
        const colour = missions.affinity(index);
        total += if (colour != null and colour == theirs) 2 else 1;
    }
    return total;
}
