//! DISPLACEMENT (R-182, R-183): a Leading Model that ends a move on a token with it pushes the
//! token off, to the spot in Base contact with the Leading Model nearest where it lay.

const std = @import("std");
const ids = @import("../ids.zig");
const tokens = @import("../abilities/tokens.zig");
const geometry = @import("../geometry.zig");
const Exec = @import("../exec.zig").Exec;
const token_file = @import("../token.zig");
const Token = token_file.Token;
const log = std.log.scoped(.actions);

/// How far past contact a token is looked for a room, in 1/100 inch, before it is left be.
const reach_max: i32 = 500;
const reach_step: i32 = geometry.limits.grid_step_hundredths;

/// Every DISPLACEMENT token the Leading Model of `unit` overlaps is set beside it.
pub fn displace(exec: *Exec, unit: ids.UnitId, leader: ids.ModelIndex) Exec.Error!void {
    const found = exec.view().findUnit(unit) orelse return;
    if (leader >= found.models.len) return;
    const lead: geometry.Circle = .{
        .centre = found.models[leader].position,
        .radius = found.models[leader].base.circle.radius,
    };
    // Ids first: moving one token changes the list.
    var overlapped: [token_file.tokens_max]u16 = undefined;
    var count: usize = 0;
    for (exec.view().tokens) |token| {
        if (!token.displacement or !geometry.circlesOverlap(lead, token.circle)) continue;
        overlapped[count] = token.id;
        count += 1;
    }
    for (overlapped[0..count]) |id| try set(exec, id, lead);
}

fn set(exec: *Exec, id: u16, lead: geometry.Circle) Exec.Error!void {
    const reader = exec.reader();
    var held: Token = undefined;
    for (reader.view.tokens) |token| {
        if (token.id == id) held = token;
    }
    var extra: i32 = 0;
    while (extra <= reach_max) : (extra += reach_step) {
        var best: ?geometry.Circle = null;
        var best_gap: i64 = std.math.maxInt(i64);
        for (0..geometry.contact_spots.direction_count) |index| {
            const size = held.circle.radius;
            const circle: geometry.Circle = .{
                .centre = geometry.contact_spots.touching(lead, size + extra, @intCast(index)),
                .radius = size,
            };
            const room: tokens.Rule = .{ .unoccupied = true, .moving = id };
            if (tokens.placeable(&reader, circle, room) != null) continue;
            const gap = geometry.int_math.distanceSquared(circle.centre, held.circle.centre);
            if (gap < best_gap) {
                best = circle;
                best_gap = gap;
            }
        }
        if (best) |circle| return exec.emit(.{ .token_moved = .{ .id = id, .circle = circle } });
    }
    log.warn("no room to set DISPLACEMENT token {d} beside the Leading Model", .{id});
}
