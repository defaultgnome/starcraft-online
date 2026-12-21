//! Mission scoring is code: one file per Mission Card, and a missing one is a compile error.

const std = @import("std");
const data = @import("data");
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const PlayerColour = @import("player.zig").PlayerColour;
const Command = @import("command.zig").Command;
const Exec = @import("exec.zig").Exec;
const GameView = @import("game_view.zig").GameView;
const Reader = @import("abilities/reader.zig").Reader;

/// A Mission's Victory Points for one player in one Round, by where they came from.
pub const Points = struct {
    /// Indexed like `GameView.markers`.
    markers: [data.DeploymentCard.mission_marker_count]u16 = @splat(0),
    /// Not tied to one Marker: Divide and Conquer's quarters.
    other: u16 = 0,
};

pub const Mission = struct {
    /// Victory Points `player` scores from the Mission in `round`.
    score: *const fn (reader: *const Reader, player: ids.PlayerId, round: u8) Points,
    /// Runs before the Roll-Off for the initiative of `round` (FAQ).
    before_initiative: ?*const fn (exec: *Exec, round: u8) Exec.Error!void = null,
    /// Runs once both players' Victory Points of the Round are added.
    after_scoring: ?*const fn (exec: *Exec) Exec.Error!void = null,
    /// Whether the Scoring Phase asks the Unit's player about this claim.
    claimable: ?*const fn (reader: *const Reader, claim: Claim) bool = null,
    /// Puts right what the Mission demands at once, after a command and before scoring.
    settle: ?*const fn (exec: *Exec) Exec.Error!void = null,
    actions: []const Command.MissionAction.Kind = &.{},
};

/// A Unit taking a Mission Marker with it; `marker` is an index.
pub const Claim = struct {
    unit: ids.UnitId,
    marker: u8,
};

pub fn settle(exec: *Exec) Exec.Error!void {
    const found = current(exec.view()) orelse return;
    if (found.settle) |hook| try hook(exec);
}

/// The game's Mission; null in a hand-built game without one.
pub fn current(view: *const GameView) ?Mission {
    return mission(view.mission orelse return null);
}

pub fn beforeInitiative(exec: *Exec, round: u8) Exec.Error!void {
    const found = current(exec.view()) orelse return;
    if (found.before_initiative) |hook| try hook(exec, round);
}

/// "Within 3"" of a Mission Marker, in 1/100 inch.
const marker_reach_hundredths = 300;

/// Any Model of `unit` Within 3" of a Marker at `position`.
pub fn nearMarker(board: *const geometry.Board, unit: ids.UnitId, position: geometry.Point) bool {
    const circle = geometry.line_of_sight.markerViewpoint(position).circle;
    for (board.bodies) |body| {
        if (body.unit != unit) continue;
        if (geometry.circlesWithin(body.circle, circle, marker_reach_hundredths)) return true;
    }
    return false;
}

/// "From the Start of the Second Round".
const marker_scoring_round_min = 2;

/// What one Controlled Mission Marker is worth to `player`; `index` is its place in the view.
pub const MarkerWorth = fn (view: *const GameView, player: ids.PlayerId, index: usize) u16;

/// What each Marker `player` Controls is worth, for Missions that score them from Round 2.
pub fn controlledMarkerPoints(
    reader: *const Reader,
    player: ids.PlayerId,
    round: u8,
    comptime worth: MarkerWorth,
) Points {
    var points: Points = .{};
    if (round < marker_scoring_round_min) return points;
    for (reader.view.markers, 0..) |marker, index| {
        if (!marker.on_battlefield or marker.controller != player) continue;
        points.markers[index] = worth(reader.view, player, index);
    }
    return points;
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
        .artefact_hunt_skirmish => @import("missions/artefact_hunt.zig").skirmish,
        .divide_and_conquer,
        .divide_and_conquer_skirmish,
        => @import("missions/divide_and_conquer.zig").mission,
        .supply_drop => @import("missions/supply_drop.zig").mission,
        .supply_drop_skirmish => @import("missions/supply_drop.zig").skirmish,
        .fire_in_the_sky,
        .fire_in_the_sky_skirmish,
        => @import("missions/fire_in_the_sky.zig").mission,
        .frontlines,
        .frontlines_skirmish,
        => @import("missions/frontlines.zig").mission,
        .gather_the_resources,
        .gather_the_resources_skirmish,
        => @import("missions/gather_the_resources.zig").mission,
        .hold_position,
        .hold_position_skirmish,
        => @import("missions/hold_position.zig").mission,
        .media_blitz,
        .media_blitz_skirmish,
        => @import("missions/media_blitz.zig").mission,
    };
}

test "every Mission Card has its scoring" {
    for (std.enums.values(data.MissionCardId)) |id| _ = mission(id);
}
