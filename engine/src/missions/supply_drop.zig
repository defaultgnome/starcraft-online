//! Supply Drop: one Marker is Activated each Round, and Controlling it scores the Round it was
//! Activated in and takes it off the battlefield.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const Mission = missions.Mission;
const Exec = @import("../exec.zig").Exec;
const MissionMarker = @import("../marker.zig").MissionMarker;
const Reader = @import("../abilities/reader.zig").Reader;

/// Standard: Markers 1 to 4 are drawn at random; Marker 5 waits for its Round.
const standard_drawn = [_]u8{ 0, 1, 2, 3 };
/// Skirmish: Markers 1, 2 and 5, from Round 2.
const skirmish_drawn = [_]u8{ 0, 1, 4 };
const skirmish_first_round = 2;
const last_marker = 4;
const last_marker_round = 5;
/// Soft limit (R-075): after this many faces naming nothing, the first candidate is taken.
const rolls_max = 64;
const log = std.log.scoped(.missions);

pub const mission: Mission = .{
    .score = score,
    .before_initiative = activateOne,
    .after_scoring = removeScored,
};

pub const skirmish: Mission = .{
    .score = score,
    .before_initiative = activateSkirmish,
    .after_scoring = removeScored,
};

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
    _ = round;
    var points: missions.Points = .{};
    for (reader.view.markers, 0..) |marker, index| {
        if (scores(marker) and marker.controller == player) {
            points.markers[index] = marker.activated_round;
        }
    }
    return points;
}

fn scores(marker: MissionMarker) bool {
    return marker.on_battlefield and marker.activated and marker.controller != null;
}

fn removeScored(exec: *Exec) Exec.Error!void {
    for (0..exec.view().markers.len) |index| {
        var marker = exec.view().markers[index];
        if (!scores(marker)) continue;
        marker.on_battlefield = false;
        try exec.emit(.{ .marker_changed = .{ .marker = @intCast(index), .value = marker } });
    }
}

fn activateOne(exec: *Exec, round: u8) Exec.Error!void {
    const index = if (round < last_marker_round)
        try draw(exec, &standard_drawn) orelse return
    else
        last_marker;
    try activate(exec, index, round);
}

fn activateSkirmish(exec: *Exec, round: u8) Exec.Error!void {
    if (round < skirmish_first_round) return;
    const index = try draw(exec, &skirmish_drawn) orelse return;
    try activate(exec, index, round);
}

fn activate(exec: *Exec, index: u8, round: u8) Exec.Error!void {
    var marker = exec.view().markers[index];
    if (marker.activated) return;
    marker.activated = true;
    marker.activated_round = round;
    try exec.emit(.{ .marker_changed = .{ .marker = index, .value = marker } });
}

/// R-075: a D6 rolled again until it names a Deactivated Marker; null if there is none.
fn draw(exec: *Exec, drawn: []const u8) Exec.Error!?u8 {
    var first: ?u8 = null;
    for (drawn) |index| {
        const marker = exec.view().markers[index];
        if (marker.activated or !marker.on_battlefield) continue;
        first = index;
        break;
    }
    if (first == null) return null;
    for (0..rolls_max) |_| {
        const face = (try exec.rollD6(1, null, .marker, null))[0];
        assert(face >= 1);
        if (std.mem.findScalar(u8, drawn, face - 1) == null) continue;
        const marker = exec.view().markers[face - 1];
        if (!marker.activated and marker.on_battlefield) return face - 1;
    }
    log.warn("no Marker named in {d} rolls; the first one left is taken", .{rolls_max});
    return first;
}
