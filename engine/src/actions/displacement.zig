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
    /// The token's Base; its centre is not read.
    shape: geometry.Circle,

    fn legal(room: TokenRoom, centre: geometry.Point) bool {
        var circle = room.shape;
        circle.centre = centre;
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

/// `lead` with `extra` more of Base around it: what the thing touches when it lies `extra` past
/// contact.
fn grown(lead: geometry.Circle, extra: i32) geometry.Circle {
    var wider = lead;
    wider.radius += extra;
    return wider;
}

/// Of the legal spots in Base contact with `lead` for the Base `thing` (its centre is not read),
/// the one nearest `from`; with none, the nearest of those a quarter inch further out, and so on.
fn nearest(
    lead: geometry.Circle,
    thing: geometry.Circle,
    from: geometry.Point,
    room: anytype,
) ?Spot {
    var extra: i32 = 0;
    while (extra <= reach_max) : (extra += reach_step) {
        var best: ?geometry.Point = null;
        var best_gap: i64 = std.math.maxInt(i64);
        for (0..geometry.contact_spots.direction_count) |index| {
            const centre = geometry.contact_spots.touchingBase(
                grown(lead, extra),
                thing,
                @intCast(index),
            );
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
    thing: geometry.Circle,
    found: Spot,
    room: anytype,
    at: geometry.Point,
) bool {
    if (!room.legal(at)) return false;
    var there = thing;
    there.centre = at;
    const past = found.extra + geometry.limits.base_contact_gap_max;
    return geometry.circlesWithin(lead, there, past);
}

fn leadOf(exec: *Exec, unit: ids.UnitId, leader: ids.ModelIndex) ?geometry.Circle {
    const found = exec.view().findUnit(unit) orelse return null;
    if (!found.onBattlefield() or leader >= found.models.len) return null;
    const model = found.models[leader];
    return model.base.at(model.position, model.facing);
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
        const room: TokenRoom = .{ .reader = &reader, .id = token.id, .shape = token.circle };
        if (nearest(lead, room.shape, token.circle.centre, room) == null) {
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
        const thing = held.base.at(held.position, held.facing);
        if (nearest(lead, thing, held.position, room) == null) {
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
    thing: geometry.Circle,
    found: Spot,
    room: anytype,
    to: ?geometry.Point,
) ?geometry.Point {
    const aim = to orelse return found.centre;
    if (accepts(lead, thing, found, room, aim)) return aim;
    // The contact band is a few hundredths wide: a tap is a direction, not a spot.
    const along = contactAimed(grown(lead, found.extra), thing, aim) orelse return null;
    return if (accepts(lead, thing, found, room, along)) along else null;
}

/// Hard limit: halvings of the widest search, in sixteenths of an inch (at most 17616).
/// Halving rounds up, so 2^15 needs this many and a pass to see it is done.
const bisection_count_max = 16;

/// Where `thing` touches `lead` on the line from `lead`'s centre towards `aim`: the first
/// sixteenth of an inch out where the rounded point is clear of `lead`. None when `aim` is that
/// centre.
fn contactAimed(
    lead: geometry.Circle,
    thing: geometry.Circle,
    aim: geometry.Point,
) ?geometry.Point {
    var overlapping: i32 = 0;
    var apart: i32 = 16 * (lead.reach() + thing.reach() + contact_gap);
    std.debug.assert(apart <= 1 << (bisection_count_max - 1));
    var placed = thing;
    for (0..bisection_count_max) |_| {
        if (apart - overlapping <= 1) break;
        const middle = overlapping + @divFloor(apart - overlapping, 2);
        placed.centre = aimed(lead.centre, aim, middle) orelse return null;
        if (geometry.circlesOverlap(lead, placed)) overlapping = middle else apart = middle;
    } else unreachable;
    return aimed(lead.centre, aim, apart);
}

fn roundDiv(numerator: i64, denominator: i64) i64 {
    return @divFloor(2 * numerator + denominator, 2 * denominator);
}

/// The point `distance16` sixteenths out from `from` in the direction of `to`; none when they are
/// one point.
fn aimed(from: geometry.Point, to: geometry.Point, distance16: i32) ?geometry.Point {
    const dx: i64 = to.x - from.x;
    const dy: i64 = to.y - from.y;
    // The length in sixteenths, so that the floor of its root costs a 32nd of an inch at most.
    const length: i64 = geometry.int_math.isqrt(@intCast(256 * (dx * dx + dy * dy)));
    if (length == 0) return null;
    return .{
        .x = from.x + @as(i32, @intCast(roundDiv(dx * distance16, length))),
        .y = from.y + @as(i32, @intCast(roundDiv(dy * distance16, length))),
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
            const room: TokenRoom = .{ .reader = &reader, .id = id, .shape = held.circle };
            const found = nearest(lead, room.shape, held.circle.centre, room).?;
            const at = spotFor(lead, room.shape, found, room, to) orelse return .end_illegal;
            then = (try stack.answer(exec, .displacement)).then;
            var circle = room.shape;
            circle.centre = at;
            try exec.emit(.{ .token_moved = .{ .id = id, .circle = circle } });
        },
        .unit => |id| {
            const staged = try followers.stageSet(exec, id, 0, null);
            const held = staged.unit.models[0];
            const rule: movement_rules.EndRule = .{ .charge = &.{asked.unit} };
            const room: UnitRoom = .{ .staged = &staged, .rule = rule };
            const thing = held.base.at(held.position, held.facing);
            const found = nearest(lead, thing, held.position, room).?;
            const at = spotFor(lead, thing, found, room, to) orelse return .end_illegal;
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

/// A room whose legal spots are clear of `lead` and at least `far` from its centre.
const FarRoom = struct {
    lead: geometry.Circle,
    thing: geometry.Circle,
    far: i64,

    fn legal(room: FarRoom, centre: geometry.Point) bool {
        var placed = room.thing;
        placed.centre = centre;
        if (geometry.circlesOverlap(room.lead, placed)) return false;
        return geometry.int_math.distanceSquared(centre, room.lead.centre) >= room.far * room.far;
    }
};

const test_oval: geometry.Base = .{ .oval = .{ .radius = 100, .half_spine = 200 } };

test "the nearest spot is looked for past the first inch, for the widest ovals" {
    const lead = test_oval.at(.{ .x = 2000, .y = 2000 }, 5);
    const thing = test_oval.at(.{ .x = 2100, .y = 2000 }, 20);
    const room: FarRoom = .{ .lead = lead, .thing = thing, .far = 800 };
    const found = nearest(lead, thing, thing.centre, room).?;
    try std.testing.expect(found.extra > 0);
    try std.testing.expect(room.legal(found.centre));
}

test "the widest search, a lead grown to reach 800 and the widest thing, ends" {
    const widest: geometry.Base = .{ .oval = .{ .radius = 128, .half_spine = 172 } };
    const lead = grown(widest.at(.{ .x = 2000, .y = 2000 }, 3), reach_max);
    const thing = widest.at(.{ .x = 0, .y = 0 }, 11);
    const spot = contactAimed(lead, thing, .{ .x = 2700, .y = 2300 }).?;
    var placed = thing;
    placed.centre = spot;
    try std.testing.expect(!geometry.circlesOverlap(lead, placed));
    try std.testing.expect(geometry.circlesWithin(lead, placed, 3));
}

test "a tap near the Leading Model's centre lands in contact, for round and oval leads" {
    const round: geometry.Base = .{ .circle = .{ .radius = 300 } };
    for ([_]geometry.Base{ round, test_oval }) |base| {
        const lead = base.at(.{ .x = 2000, .y = 2000 }, 9);
        const thing = round.at(.{ .x = 2000, .y = 2000 }, 0);
        const room: FarRoom = .{ .lead = lead, .thing = thing, .far = 0 };
        const found = nearest(lead, thing, thing.centre, room).?;
        for ([_]geometry.Point{ .{ .x = 2003, .y = 2002 }, .{ .x = 1998, .y = 2003 } }) |tap| {
            const at = spotFor(lead, thing, found, room, tap).?;
            var placed = thing;
            placed.centre = at;
            try std.testing.expect(!geometry.circlesOverlap(lead, placed));
        }
    }
}
