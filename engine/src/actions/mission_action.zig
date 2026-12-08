//! The Actions a Mission adds: Sabotage (Fire in the Sky) and Gather (Gather the Resources),
//! each an Assault Action in place of a standard one.

const std = @import("std");
const assert = std.debug.assert;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const scene = @import("../query/scene.zig");
const Scratch = @import("../query/Scratch.zig");
const scoring = @import("../flow/scoring.zig");
const ActionKind = @import("../action.zig").ActionKind;
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Kind = Command.MissionAction.Kind;

const sabotage_level_min = 1;
const sabotage_level_max = 3;
const gather_victory_points = 1;

/// The activation flow has checked the Phase, the owner and that the Unit is on the battlefield.
pub fn handle(exec: *Exec, action: Command.MissionAction) Exec.Error!?Rejection {
    const view = exec.view();
    const board = exec.scratch.boardOf(view) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        // The server's own view loads.
        else => unreachable,
    };
    if (refusal(view, board, action)) |why| return why;
    switch (action.kind) {
        .sabotage_up, .sabotage_down => {
            var marker = view.markers[action.marker];
            if (action.kind == .sabotage_up) {
                marker.sabotage_level += 1;
            } else {
                marker.sabotage_level -= 1;
            }
            try exec.emit(.{ .marker_changed = .{ .marker = action.marker, .value = marker } });
        },
        .gather => {
            try exec.emit(.{ .victory_points_scored = .{
                .player = view.findUnit(action.unit).?.owner,
                .amount = gather_victory_points,
                .supply = false,
            } });
            // R-071.
            _ = try scoring.checkInstantWin(exec);
        },
    }
    return null;
}

/// The Mission Action `unit` could perform at some Marker now, as `legalActions` lists it.
pub fn offered(asking: *const Reader, unit: ids.UnitId) ?ActionKind {
    const view = asking.view;
    const id = view.mission orelse return null;
    const kinds = missions.mission(id).actions;
    if (kinds.len == 0) return null;
    // `legalActions` has no allocator to take: the Board is built on the stack.
    var buffer: [scene.board_bytes_max]u8 align(@alignOf(geometry.Body)) = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    // The caller's view loads (`wasm_abi` checks the browser's), so a failure here is a bug and
    // `loadBoard` panics.
    var scratch: Scratch = .{ .arena = fixed.allocator() };
    const reader: Reader = .{ .view = view, .scratch = &scratch, .lookup = asking.lookup };
    const board = reader.loadBoard();
    // The buffer holds the fullest Board that loads.
    assert(scratch.failure == null);
    for (kinds) |kind| {
        for (0..view.markers.len) |index| {
            const action: Command.MissionAction = .{
                .unit = unit,
                .marker = @intCast(index),
                .kind = kind,
            };
            if (refusal(view, board, action) != null) continue;
            return if (kind == .gather) .gather else .sabotage;
        }
    }
    return null;
}

fn refusal(
    view: *const GameView,
    board: *const geometry.Board,
    action: Command.MissionAction,
) ?Rejection {
    const id = view.mission orelse return .not_eligible_now;
    const kinds = missions.mission(id).actions;
    if (std.mem.findScalar(Kind, kinds, action.kind) == null) return .not_eligible_now;
    const unit = view.findUnit(action.unit).?;
    // A command deferred past a Reaction Window may find its Unit gone.
    if (!unit.onBattlefield()) return .unit_in_reserves;
    if (action.marker >= view.markers.len) return .target_illegal;
    const marker = view.markers[action.marker];
    // R-077.
    if (!marker.on_battlefield or marker.controller != unit.owner) return .target_illegal;
    const permitted = switch (action.kind) {
        .sabotage_up => marker.sabotage_level < sabotage_level_max,
        .sabotage_down => marker.sabotage_level > sabotage_level_min,
        .gather => missions.affinity(action.marker) != view.players[unit.owner].colour,
    };
    if (!permitted) return .target_illegal;
    for (view.units) |other| {
        if (geometry.engagement.unitsEngaged(board, unit.id, other.id)) return .unit_engaged;
    }
    if (!missions.nearMarker(board, unit.id, marker.position)) return .target_out_of_range;
    return null;
}

test "a Mission Action of a Unit no longer on the battlefield is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    try exec.emit(.{ .mission_set = .fire_in_the_sky });
    const action: Command.MissionAction = .{ .unit = 1, .marker = 0, .kind = .sabotage_up };
    try std.testing.expectEqual(.unit_in_reserves, try handle(&exec, action));
}
