//! DISPLACEMENT (R-182, R-183, R-198): a Leading Model that ends a move on a token or a Model
//! with it pushes that off. The Leading Model's player aims the spot: it is set in Base contact
//! with the Leading Model in the direction aimed, or as close to it as a legal spot can be. The
//! clock takes the legal spot nearest where the thing lay. What the move still owes (Reactions,
//! passives) waits until the last thing is set.

const std = @import("std");
const ids = @import("../ids.zig");
const followers = @import("followers.zig");
const movement_rules = geometry.movement_rules;
const tokens = @import("../abilities/tokens.zig");
const geometry = @import("../geometry.zig");
const scene = @import("../query/scene.zig");
const stack = @import("../decision_stack.zig");
const ActionKind = @import("../action.zig").ActionKind;
const Decision = @import("../decision.zig").Decision;
const DeployVia = @import("../command.zig").DeployVia;
const notify = @import("../abilities/notify.zig");
const reactions = @import("../reactions.zig");
const Trigger = @import("../trigger.zig").Trigger;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const log = std.log.scoped(.actions);

/// How far past contact a token is looked for a room, in 1/100 inch, before it is left be.
const reach_max: i32 = 500;
const reach_step: i32 = geometry.limits.grid_step_hundredths;
/// What `contact_spots.touching` aims past touching.
const contact_gap: i32 = 1;

/// What waits on the answer: the next thing to set is looked for again once this one is set,
/// and then what the move ended with.
pub const DisplacementResolution = struct {
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    then: Then,
};

/// What the move does once nothing is left to set.
pub const Then = union(enum) {
    /// A move of that Action: Reactions and passives to its end are offered.
    move_ended: ActionKind,
    /// A Deploy move: its Reactions, then as `move_ended`.
    deployed,
    /// A Deploy at a Faction Indicator, asked from an ability: its passives hear it.
    arrived: DeployVia,
};

/// The nearest legal spot, and how far past contact (`extra`) it lay.
const Spot = struct {
    centre: geometry.Point,
    extra: i32,
};

/// The spots a token may take.
const TokenRoom = struct {
    reader: *const Reader,
    id: u16,
    radius: i32,

    fn legal(room: TokenRoom, centre: geometry.Point) bool {
        const circle: geometry.Circle = .{ .centre = centre, .radius = room.radius };
        const rule: tokens.Rule = .{ .unoccupied = true, .moving = room.id };
        return tokens.placeable(room.reader, circle, rule) == null;
    }
};

/// The spots a Unit's one Model may end on: not within Engagement Range of an enemy except the
/// mover's own Unit (an enemy Flying Leading Model).
const UnitRoom = struct {
    staged: *const followers.Staged,
    rule: movement_rules.EndRule,

    fn legal(room: UnitRoom, centre: geometry.Point) bool {
        // A Follower's test: no spot on another Unit with DISPLACEMENT or on a token.
        return movement_rules.followerEndpointLegal(&room.staged.obstacles, room.rule, centre);
    }
};

/// Of the legal spots in Base contact with `lead` for a Base of `size`, the one nearest `from`;
/// with none, the nearest of those a quarter inch further out, and so on.
fn nearest(lead: geometry.Circle, size: i32, from: geometry.Point, room: anytype) ?Spot {
    var extra: i32 = 0;
    while (extra <= reach_max) : (extra += reach_step) {
        var best: ?geometry.Point = null;
        var best_gap: i64 = std.math.maxInt(i64);
        for (0..geometry.contact_spots.direction_count) |index| {
            const centre = geometry.contact_spots.touching(lead, size + extra, @intCast(index));
            if (!room.legal(centre)) continue;
            const gap = geometry.int_math.distanceSquared(centre, from);
            if (gap < best_gap) {
                best = centre;
                best_gap = gap;
            }
        }
        if (best) |centre| return .{ .centre = centre, .extra = extra };
    }
    return null;
}

/// Whether `at` is legal and no further from `lead` than `found`, give or take the gap that
/// still counts as Base contact.
fn accepts(
    lead: geometry.Circle,
    size: i32,
    found: Spot,
    room: anytype,
    at: geometry.Point,
) bool {
    if (!room.legal(at)) return false;
    const reach: i64 = lead.radius + size + found.extra + geometry.limits.base_contact_gap_max;
    return geometry.int_math.distanceSquared(at, lead.centre) <= reach * reach;
}

fn leadOf(exec: *Exec, unit: ids.UnitId, leader: ids.ModelIndex) ?geometry.Circle {
    const found = exec.view().findUnit(unit) orelse return null;
    if (!found.onBattlefield() or leader >= found.models.len) return null;
    return .{
        .centre = found.models[leader].position,
        .radius = found.models[leader].base.circle.radius,
    };
}

/// Sets what the Leading Model of `unit` overlaps, asking its player where each goes, then does
/// what the move ended with.
pub fn displace(
    exec: *Exec,
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    then: Then,
) Exec.Error!void {
    if (try askNext(exec, unit, leader, then)) return;
    switch (then) {
        .move_ended => |action| try followers.endMove(exec, unit, leader, action),
        .deployed => {
            try reactions.offer(exec, .{ .unit_deployed = .{ .unit = unit } });
            try followers.endMove(exec, unit, leader, .deploy);
        },
        .arrived => |via| {
            if (exec.view().findUnit(unit).?.onBattlefield()) {
                try notify.fire(exec, .{ .move_ended = .{
                    .unit = unit,
                    .action = .deploy,
                    .leader = leader,
                } });
            }
            try notify.fire(exec, .{ .entered_battlefield = .{ .unit = unit, .via = via } });
        },
    }
}

/// Asks the Leading Model's player where the first DISPLACEMENT token or Unit the Leading Model
/// of `unit` overlaps goes (tokens in the order they were set, then Units by id); whether it
/// asked. Answering asks about the next.
pub fn askNext(
    exec: *Exec,
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    then: Then,
) Exec.Error!bool {
    const lead = leadOf(exec, unit, leader) orelse return false;
    const owner = exec.view().findUnit(unit).?.owner;
    const waiting: DisplacementResolution = .{ .unit = unit, .leader = leader, .then = then };
    const reader = exec.reader();
    for (exec.view().tokens) |token| {
        if (!token.displacement or !geometry.circlesOverlap(lead, token.circle)) continue;
        const room: TokenRoom = .{
            .reader = &reader,
            .id = token.id,
            .radius = token.circle.radius,
        };
        if (nearest(lead, room.radius, token.circle.centre, room) == null) {
            log.warn("no room to set DISPLACEMENT token {d} beside the Leading Model", .{token.id});
            continue;
        }
        try ask(exec, owner, waiting, .{ .token = token.id });
        return true;
    }
    // R-198: each other Unit with Gliding that `lead` overlaps. Gliding is printed on one-Model
    // Units, so the first Model stands for it.
    for (exec.view().units) |other| {
        if (other.id == unit or !other.onBattlefield()) continue;
        const body = scene.bodyOf(exec.state.public.rules_version, &other, 0);
        if (!body.displacement or !geometry.circlesOverlap(lead, body.circle)) continue;
        const staged = try followers.stageSet(exec, other.id, 0, null);
        const room: UnitRoom = .{ .staged = &staged, .rule = .{ .charge = &.{unit} } };
        const held = staged.unit.models[0];
        if (nearest(lead, held.base.circle.radius, held.position, room) == null) {
            log.warn("no room to set the Unit {d} with DISPLACEMENT", .{other.id});
            continue;
        }
        try ask(exec, owner, waiting, .{ .unit = other.id });
        return true;
    }
    return false;
}

fn ask(
    exec: *Exec,
    player: ids.PlayerId,
    waiting: DisplacementResolution,
    thing: Decision.Displacement.Thing,
) Exec.Error!void {
    try stack.ask(exec, .{ .displacement = .{
        .player = player,
        .unit = waiting.unit,
        .leader = waiting.leader,
        .thing = thing,
    } }, .{ .answer = .{ .displacement = waiting } });
}

/// The player's answer: `to` is aimed at, and the thing goes where that line meets the Leading
/// Model's contact distance, unless `to` is a spot as good as that already.
pub fn handleDisplace(exec: *Exec, to: geometry.Point) Exec.Error!?Rejection {
    if (!stack.pairedWith(exec, .displacement)) return .wrong_decision;
    const map = exec.view().map;
    if (to.x < 0 or to.y < 0 or to.x > map.width or to.y > map.height) return .end_illegal;
    return set(exec, to);
}

/// The clock: the spot nearest where the thing lay.
pub fn handleTimeout(exec: *Exec) Exec.Error!?Rejection {
    const refused = try set(exec, null);
    std.debug.assert(refused == null);
    return null;
}

/// Where the thing goes for the aim `to` (null: the clock), or null when nowhere.
fn spotFor(
    lead: geometry.Circle,
    size: i32,
    found: Spot,
    room: anytype,
    to: ?geometry.Point,
) ?geometry.Point {
    const aim = to orelse return found.centre;
    if (accepts(lead, size, found, room, aim)) return aim;
    // The contact band is a few hundredths wide: a tap is a direction, not a spot.
    const reach = lead.radius + size + found.extra + contact_gap;
    const along = aimed(lead.centre, aim, reach) orelse return null;
    return if (accepts(lead, size, found, room, along)) along else null;
}

fn roundDiv(numerator: i64, denominator: i64) i64 {
    return @divFloor(2 * numerator + denominator, 2 * denominator);
}

/// The point `distance` from `from` in the direction of `to`; none when they are one point.
fn aimed(from: geometry.Point, to: geometry.Point, distance: i32) ?geometry.Point {
    const dx: i64 = to.x - from.x;
    const dy: i64 = to.y - from.y;
    // The length in sixteenths, so that the floor of its root costs a 32nd of an inch at most.
    const length: i64 = geometry.int_math.isqrt(@intCast(256 * (dx * dx + dy * dy)));
    if (length == 0) return null;
    return .{
        .x = from.x + @as(i32, @intCast(roundDiv(dx * distance * 16, length))),
        .y = from.y + @as(i32, @intCast(roundDiv(dy * distance * 16, length))),
    };
}

fn set(exec: *Exec, to: ?geometry.Point) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.displacement;
    // Asked only of a thing with a spot, and nothing has moved since.
    const lead = leadOf(exec, asked.unit, asked.leader).?;
    var then: Then = undefined;
    switch (asked.thing) {
        .token => |id| {
            const reader = exec.reader();
            const held = for (reader.view.tokens) |token| {
                if (token.id == id) break token;
            } else unreachable;
            const room: TokenRoom = .{ .reader = &reader, .id = id, .radius = held.circle.radius };
            const found = nearest(lead, room.radius, held.circle.centre, room).?;
            const at = spotFor(lead, room.radius, found, room, to) orelse return .end_illegal;
            then = (try stack.answer(exec, .displacement)).then;
            const circle: geometry.Circle = .{ .centre = at, .radius = room.radius };
            try exec.emit(.{ .token_moved = .{ .id = id, .circle = circle } });
        },
        .unit => |id| {
            const staged = try followers.stageSet(exec, id, 0, null);
            const held = staged.unit.models[0];
            const rule: movement_rules.EndRule = .{ .charge = &.{asked.unit} };
            const room: UnitRoom = .{ .staged = &staged, .rule = rule };
            const size = held.base.circle.radius;
            const found = nearest(lead, size, held.position, room).?;
            const at = spotFor(lead, size, found, room, to) orelse return .end_illegal;
            then = (try stack.answer(exec, .displacement)).then;
            const line = try exec.arena.dupe(geometry.Point, &.{ held.position, at });
            const outcome = try followers.placeAll(exec, &staged, .{
                .path = line,
                .rule = rule,
                .manual = &.{},
            });
            std.debug.assert(outcome == .placed);
        },
    }
    try displace(exec, asked.unit, asked.leader, then);
    return null;
}
