//! Mission scoring is code: one file per Mission Card, and a missing one is a compile error.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");
const PlayerColour = @import("player.zig").PlayerColour;
const Command = @import("command.zig").Command;
const Exec = @import("exec.zig").Exec;
const GameView = @import("game_view.zig").GameView;
const Reader = @import("abilities/reader.zig").Reader;

pub const Mission = struct {
    /// Victory Points `player` scores from the Mission in `round`.
    score: *const fn (reader: *const Reader, player: ids.PlayerId, round: u8) u16,
    round_started: ?*const fn (ctx: *MissionCtx) Exec.Error!void = null,
    actions: []const Command.MissionAction.Kind = &.{},
};

pub const MissionCtx = struct {
    exec: *Exec,
};

/// "From the Start of the Second Round".
const marker_scoring_round_min = 2;

/// What one Controlled Mission Marker is worth to `player`; `index` is its place in the view.
pub const MarkerWorth = fn (view: *const GameView, player: ids.PlayerId, index: usize) u16;

/// The sum over the Markers `player` Controls, for Missions that score them from Round 2.
pub fn controlledMarkerPoints(
    reader: *const Reader,
    player: ids.PlayerId,
    round: u8,
    comptime worth: MarkerWorth,
) u16 {
    if (round < marker_scoring_round_min) return 0;
    var total: u16 = 0;
    for (reader.view.markers, 0..) |marker, index| {
        if (!marker.on_battlefield or marker.controller != player) continue;
        total +|= worth(reader.view, player, index);
    }
    return total;
}

/// Rules 9.2 step 4: Markers 1 and 3 are Red's, 2 and 4 Blue's, 5 Neutral (null). `marker` is
/// an index, so 0 is Mission Marker 1.
pub fn affinity(marker: usize) ?PlayerColour {
    return switch (marker) {
        0, 2 => .red,
        1, 3 => .blue,
        else => null,
    };
}

pub fn mission(id: data.MissionCardId) Mission {
    return switch (id) {
        .artefact_hunt => @import("missions/artefact_hunt.zig").mission,
        .divide_and_conquer => @import("missions/divide_and_conquer.zig").mission,
        .supply_drop => @import("missions/supply_drop.zig").mission,
        .fire_in_the_sky => @import("missions/fire_in_the_sky.zig").mission,
        .frontlines => @import("missions/frontlines.zig").mission,
        .gather_the_resources => @import("missions/gather_the_resources.zig").mission,
        .hold_position => @import("missions/hold_position.zig").mission,
    };
}

test "every Mission Card has its scoring" {
    for (std.enums.values(data.MissionCardId)) |id| _ = mission(id);
}
