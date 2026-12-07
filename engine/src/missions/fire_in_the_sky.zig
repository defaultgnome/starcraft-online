//! Fire in the Sky: a Controlled Marker not of one's own colour scores its Sabotage Level.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) u16 {
    if (round < missions.marker_scoring_round_min) return 0;
    const own = reader.view.players[player].colour;
    var total: u16 = 0;
    for (reader.view.markers, 0..) |marker, index| {
        if (!marker.on_battlefield or marker.controller != player) continue;
        const colour = missions.affinity(index);
        if (colour != null and colour == own) continue;
        total +|= marker.sabotage_level;
    }
    return total;
}
