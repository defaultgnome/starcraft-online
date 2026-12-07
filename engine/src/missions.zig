//! Mission scoring is code: one file per Mission Card, and a missing one is a compile error.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");
const Command = @import("command.zig").Command;
const Exec = @import("exec.zig").Exec;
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
