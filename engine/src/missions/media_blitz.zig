//! Media Blitz: from Round 2 a Controlled Marker scores by whose colour it wears, and the worth
//! shifts after Round 3.

const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: missions.Mission = .{ .score = score };

/// Rounds 2 and 3 pay the early table; Rounds 4 and 5 the late one.
const early_round_max = 3;

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    return missions.controlledMarkerPoints(reader, player, round, worth);
}

fn worth(view: *const GameView, player: ids.PlayerId, index: usize) u16 {
    const early = view.round <= early_round_max;
    const colour = missions.affinity(index) orelse return if (early) 3 else 2;
    if (colour == view.players[1 - player].colour) return if (early) 2 else 1;
    return if (early) 1 else 0;
}
