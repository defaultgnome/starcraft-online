//! Frontlines: 1 VP a Controlled Marker, 2 more for one taken from the Opponent this Round.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    return missions.controlledMarkerPoints(reader, player, round, worth);
}

fn worth(view: *const GameView, player: ids.PlayerId, index: usize) u16 {
    const taken = view.markers[index].controller_round_start == 1 - player;
    return if (taken) 3 else 1;
}
