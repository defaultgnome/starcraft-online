//! Everything one player may see of a game (ADR-0012). The browser holds this and runs the same
//! `apply` and queries on it as the server.

const std = @import("std");
const ids = @import("ids.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const Decision = @import("decision.zig").Decision;
const Phase = @import("phase.zig").Phase;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Unit = @import("unit.zig").Unit;

pub const GameView = struct {
    rules_version: RulesVersion,
    /// 1 to `round_count_max`.
    round: u8,
    phase: Phase,
    map: Battlefield,
    units: []const Unit,
    /// Bottom first: the last entry is the top, who acts next.
    decisions: []const Decision,

    pub fn decisionTop(view: *const GameView) ?Decision {
        if (view.decisions.len == 0) return null;
        return view.decisions[view.decisions.len - 1];
    }

    pub fn findUnit(view: *const GameView, unit_id: ids.UnitId) ?*const Unit {
        for (view.units) |*unit| {
            if (unit.id == unit_id) return unit;
        }
        return null;
    }
};

/// Hard limit: a game lasts up to 5 rounds (rules 8.1).
pub const round_count_max = 5;

test "the web fixture parses as a GameView" {
    const geometry = @import("geometry.zig");
    const fixture = @embedFile("game_view_fixture");
    const parsed = try std.json.parseFromSlice(GameView, std.testing.allocator, fixture, .{});
    defer parsed.deinit();
    const view = parsed.value;

    try std.testing.expectEqual(@as(usize, 2), view.units.len);
    try std.testing.expect(view.map.terrain.len >= 2);
    for (view.map.terrain) |terrain| {
        try std.testing.expect(geometry.isConvex(terrain.footprint));
    }
    try std.testing.expect(view.round >= 1);
    try std.testing.expect(view.round <= round_count_max);
    try std.testing.expect(view.decisionTop() != null);
}
