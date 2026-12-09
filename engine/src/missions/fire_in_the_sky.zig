//! Fire in the Sky: a Controlled Marker not of one's own colour scores its Sabotage Level.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{
    .score = score,
    .actions = &.{ .sabotage_up, .sabotage_down },
};

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    return missions.controlledMarkerPoints(reader, player, round, worth);
}

fn worth(view: *const GameView, player: ids.PlayerId, index: usize) u16 {
    const level = view.markers[index].sabotage_level;
    const colour = missions.affinity(index) orelse return level;
    return if (colour == view.players[player].colour) 0 else level;
}
