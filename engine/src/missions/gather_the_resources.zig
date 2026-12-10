//! Gather the Resources: 2 VP for each Controlled Marker of the Opponent's colour.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score, .actions = &.{.gather} };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    return missions.controlledMarkerPoints(reader, player, round, worth);
}

fn worth(view: *const GameView, player: ids.PlayerId, index: usize) u16 {
    const colour = missions.affinity(index) orelse return 0;
    return if (colour == view.players[1 - player].colour) 2 else 0;
}
