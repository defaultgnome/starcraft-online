//! The Charge Action (rules 8.7.7): `declare` names the targets and opens the Reaction Windows;
//! `resume` then rolls the Charge Roll Distance and offers `charge_rolled`; the move is the
//! charger's `charge_move` answer. Once it has arrived come IMPACT, then `charge_succeeded`.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const characteristics = @import("../rules/characteristics.zig");
const chargeRefusal = @import("../rules/charge_eligibility.zig").chargeRefusal;
const content = @import("../content.zig");
const followers = @import("followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const impact = @import("../abilities/impact.zig");
const movement = @import("movement.zig");
const notify = @import("../abilities/notify.zig");
const reactions = @import("../reactions.zig");
const scene = @import("../query/scene.zig");
const stack = @import("../decision_stack.zig");
const target_queries = @import("../query/targets.zig");
const Command = @import("../command.zig").Command;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Resolution = @import("../resolution.zig").Resolution;
const Trigger = @import("../trigger.zig").Trigger;
const Point = geometry.Point;

const command_targets_max = impact.targets_max;
const charge_dice_count_max = target_queries.charge_dice_count_max;
const chargeRollOf = target_queries.chargeRollOf;

const log = std.log.scoped(.charge);

/// A declared Charge until IMPACT and `charge_succeeded` are done with it.
pub const ChargeResolution = struct {
    unit: ids.UnitId,
    /// The declared targets still on the battlefield, in the Exec's arena; the first is the one
    /// the engine's own end heads for (R-050).
    targets: []const ids.UnitId,
    /// Every declared target, in order: what `ChargeMove.impact` and `nominated_at` index.
    declared: []const ids.UnitId,
    leader: ids.ModelIndex,
    /// Where the Model of each declared target the charger nominated stood; empty for none.
    /// A Model is found again by its place, as removing a Model moves later indices down; one
    /// no longer there (destroyed or moved) leaves the nearest Model to head for.
    nominated_at: []const Point = &.{},
    /// False for a second Charge (Lightning Dash).
    impact: bool = true,
    stage: Stage = .declared,
    /// The Charge Roll's dice; the highest counts.
    rolled: []const Event.DieFace = &.{},
    /// Inches added to the highest die.
    bonus: u8 = 0,
    /// The charger's Impact Dice for each declared target; empty is R-102's default.
    allocation: []const u16 = &.{},

    pub const Stage = enum {
        /// Its Reaction Windows are open: the roll waits.
        declared,
        /// `charge_rolled` windows are open: the distance waits.
        rolled,
        /// The charger is asked for the move (`charge_move` takes it off the stack).
        moving,
        /// Whatever the move opened is answered first: IMPACT waits.
        arrived,
        /// IMPACT is done: `charge_succeeded` waits.
        succeeded,
    };
};

/// A Charge as the command or an ability declares it.
pub const Declared = struct {
    unit: ids.UnitId,
    targets: []const ids.UnitId,
    leader: ids.ModelIndex = 0,
    nominated: []const ids.ModelIndex = &.{},
    ignore_engaged: bool = false,
    impact: bool = true,
};

pub fn declare(exec: *Exec, declared: Command.DeclareCharge) Exec.Error!?Rejection {
    return declareFrom(exec, .{
        .unit = declared.unit,
        .targets = declared.targets,
        .leader = declared.leader,
        .nominated = declared.nominated,
    });
}

/// `declare` for the command and for abilities (`Ctx.declareCharge`).
pub fn declareFrom(exec: *Exec, declared: Declared) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(declared.unit) orelse return .unit_not_found;
    if (!unit.onBattlefield()) return .unit_in_reserves;
    if (declared.leader >= unit.models.len) return .end_illegal;
    const reader = exec.reader();
    if (chargeRefusal(&reader, unit.id)) |why| {
        if (why != .unit_engaged or !declared.ignore_engaged) return why;
    }
    const speed = characteristics.speed(&reader, unit.id) orelse return .not_eligible_now;
    if (declared.targets.len > command_targets_max) return .target_illegal;
    if (!targetsLegal(exec, unit.owner, declared.targets)) return .charge_targets_illegal;
    if (nominatedRefusal(exec.view(), declared)) |refused| return refused;
    const targets = try exec.arena.dupe(ids.UnitId, declared.targets);
    const resolution: ChargeResolution = .{
        .unit = unit.id,
        .targets = targets,
        .declared = targets,
        .leader = declared.leader,
        .nominated_at = try nominatedPlaces(exec, declared),
        .impact = declared.impact,
    };
    // R-089: a Charge that even a 6 could not complete is refused before anything is rolled.
    const bonus = chargeRollOf(&reader, unit.id).bonus;
    const staged = try followers.stage(exec, resolution.unit, resolution.leader, null);
    const best = target_queries.charge_roll_max_inches +| bonus;
    const furthest = target_queries.chargeDistance(speed, best);
    switch (try findEnd(exec, &staged, &resolution, furthest)) {
        .path => {},
        .none => return .charge_targets_illegal,
        .too_complex => return .path_blocked,
    }
    const charge: Event.ChargeDeclared = .{
        .unit = resolution.unit,
        .targets = resolution.targets,
    };
    try exec.emit(.{ .charge_declared = charge });
    try stack.wait(exec, .{ .charge = resolution });
    try notify.fire(exec, .{ .charge_declared = charge });
    return null;
}

pub fn @"resume"(
    exec: *Exec,
    resolution: *ChargeResolution,
) Exec.Error!void {
    switch (resolution.stage) {
        .declared => try roll(exec, resolution),
        .rolled => try measure(exec, resolution),
        // Taken off the stack by its handlers (`move`, `moveDefault`) through `answer`.
        .moving => unreachable,
        .arrived => try strike(exec, resolution),
        .succeeded => {
            if (!exec.reader().onBattlefield(resolution.unit)) return;
            const standing = try standingOf(exec, resolution);
            try notify.fire(exec, .{ .charge_succeeded = .{
                .unit = standing.unit,
                .targets = standing.targets,
            } });
        },
    }
}

/// The Charge Roll Distance in 1/100 inch: Speed, the highest die and the bonus (R-103).
pub fn rolledDistance(speed_inches: u8, rolled: []const Event.DieFace, bonus: u8) u32 {
    assert(rolled.len > 0);
    const highest: u8 = std.mem.max(Event.DieFace, rolled);
    return target_queries.chargeDistance(speed_inches, highest +| bonus);
}

/// Rolls `count` more dice into the Charge Roll waiting on this Reaction (Pneumatized
/// Carapace, R-103).
pub fn addDice(exec: *Exec, player: ids.PlayerId, count: u8) Exec.Error!?Rejection {
    const index = waitingRoll(exec) orelse return .not_eligible_now;
    const held = exec.state.resolving[index].kind.charge.rolled;
    const room: u8 = @intCast(charge_dice_count_max -| held.len);
    if (count > room) log.warn("{d} Charge dice asked for, only {d} rolled", .{
        held.len + count,
        charge_dice_count_max,
    });
    const more = try exec.rollD6(@min(count, room), player, .charge, null);
    const resolving = try stack.writable(exec);
    const waiting = &resolving[index].kind.charge;
    waiting.rolled = try std.mem.concat(exec.arena, Event.DieFace, &.{ held, more });
    return null;
}

/// A Charge that has arrived rolls no IMPACT (Incinerator Gauntlets): nothing if `unit` is not
/// in the middle of one.
pub fn dropImpact(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    const index = arrivedIndex(exec, unit) orelse return;
    const resolving = try stack.writable(exec);
    resolving[index].kind.charge.impact = false;
}

/// The topmost Charge of `unit` that has arrived, on the stack.
fn arrivedIndex(exec: *const Exec, unit: ids.UnitId) ?usize {
    var index = exec.state.resolving.len;
    while (index > 0) {
        index -= 1;
        const kind = exec.state.resolving[index].kind;
        if (kind != .charge or kind.charge.unit != unit) continue;
        if (kind.charge.stage == .arrived) return index;
    }
    return null;
}

pub fn move(exec: *Exec, charge_move: Command.ChargeMove) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.charge_move;
    const charge = try standingOf(exec, &try close(exec));
    if (charge.targets.len == 0) return .target_illegal;
    const command: Command.UnitPath = .{
        .unit = charge.unit,
        .leader = charge.leader,
        .to = charge_move.to,
        .waypoints = charge_move.waypoints,
        .followers = charge_move.followers,
        .facing = charge_move.facing,
        .follower_facings = charge_move.follower_facings,
    };
    if (movement.pointsProblem(exec, command)) |rejection| return rejection;
    const standing = try followers.stage(exec, charge.unit, charge.leader, null);
    const staged = standing.turned(command.facing, command.follower_facings);
    const rule: geometry.movement_rules.EndRule = .{ .charge = charge.targets };
    const path = switch (try movement.leaderPath(exec, &staged, command, rule, asked.distance)) {
        .path => |path| path,
        .rejected => |rejection| return rejection,
    };
    const obstacles = &staged.obstacles;
    if (!geometry.movement_rules.chargeEndpointLegal(obstacles, path, charge.targets)) {
        return .end_illegal;
    }
    if (try leaderCouldTouch(exec, &staged, charge, path, asked.distance)) {
        return .charge_priority;
    }
    const arrival: Arrival = .{
        .path = path,
        .manual = command.followers,
        .allocation = charge_move.impact,
    };
    return arrive(exec, &staged, charge, arrival);
}

/// R-218: the Leading Model ends only within Engagement Range, though an end in Base-to-Base
/// contact with a target is within the Charge Roll Distance.
fn leaderCouldTouch(
    exec: *Exec,
    staged: *const followers.Staged,
    charge: ChargeResolution,
    path: []const Point,
    distance: u32,
) Exec.Error!bool {
    const obstacles = &staged.obstacles;
    const after = geometry.movement_rules.boardAfterPath(obstacles.board, obstacles.mover, path);
    const end = path[path.len - 1];
    const tier = geometry.movement_rules.chargeTier(&after, obstacles.mover, end, charge.targets);
    if (tier == 3) return false;
    return geometry.charge_end.contactReachable(
        exec.arena,
        obstacles,
        staged.start(),
        distance,
        charge.targets,
    );
}

/// A timeout at `charge_move`: the engine's own end of the Charge.
pub fn moveDefault(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.charge_move;
    assert(asked.player == player);
    const charge = try standingOf(exec, &try close(exec));
    if (charge.targets.len == 0) {
        try fail(exec, charge.unit);
        return null;
    }
    const staged = try followers.stage(exec, charge.unit, charge.leader, null);
    switch (try findEnd(exec, &staged, &charge, asked.distance)) {
        .path => |path| return arrive(exec, &staged, charge, .{ .path = path }),
        // `measure` found one on this same board.
        .none, .too_complex => unreachable,
    }
}

/// Rolls the Charge Roll and offers `charge_rolled`.
fn roll(
    exec: *Exec,
    resolution: *const ChargeResolution,
) Exec.Error!void {
    const reader = exec.reader();
    // A Reaction may have destroyed the charger or a target.
    if (!reader.onBattlefield(resolution.unit)) return;
    var waiting = try standingOf(exec, resolution);
    const asked = chargeRollOf(&reader, waiting.unit);
    if (asked.dice > charge_dice_count_max) {
        log.warn("{d} Charge dice asked for, only {d} rolled", .{
            asked.dice,
            charge_dice_count_max,
        });
    }
    const dice = std.math.clamp(asked.dice, 1, charge_dice_count_max);
    const player = reader.owner(waiting.unit);
    const rolled = try exec.rollD6(dice, player, .charge, null);
    if (waiting.targets.len == 0) return fail(exec, waiting.unit);
    waiting.stage = .rolled;
    waiting.rolled = rolled;
    waiting.bonus = asked.bonus;
    try stack.wait(exec, .{ .charge = waiting });
    const rolled_trigger: Trigger = .{ .charge_rolled = .{
        .unit = waiting.unit,
        .targets = waiting.targets,
        .results = rolled,
    } };
    try reactions.offer(exec, rolled_trigger);
    try notify.notify(exec, rolled_trigger);
}

/// After the `charge_rolled` windows: the distance, with the Speed as it is now (R-049).
fn measure(exec: *Exec, resolution: *const ChargeResolution) Exec.Error!void {
    const reader = exec.reader();
    if (!reader.onBattlefield(resolution.unit)) return;
    var waiting = try standingOf(exec, resolution);
    if (waiting.targets.len == 0) return fail(exec, waiting.unit);
    const speed = characteristics.speed(&reader, waiting.unit) orelse 0;
    const distance = rolledDistance(speed, waiting.rolled, waiting.bonus);
    const staged = try followers.stage(exec, waiting.unit, waiting.leader, null);
    if (try findEnd(exec, &staged, &waiting, distance) != .path) {
        return fail(exec, waiting.unit);
    }
    waiting.stage = .moving;
    try stack.ask(exec, .{ .charge_move = .{
        .player = reader.owner(waiting.unit),
        .unit = waiting.unit,
        .distance = distance,
    } }, .{ .answer = .{ .charge = waiting } });
}

/// IMPACT, the first target's on top, with `charge_succeeded` waiting beneath.
fn strike(
    exec: *Exec,
    resolution: *const ChargeResolution,
) Exec.Error!void {
    if (!exec.reader().onBattlefield(resolution.unit)) return;
    var succeeded = resolution.*;
    succeeded.stage = .succeeded;
    try stack.wait(exec, .{ .charge = succeeded });
    if (!resolution.impact) return;
    try impact.start(exec, .{
        .unit = resolution.unit,
        .targets = resolution.declared,
    }, resolution.allocation);
}

/// The Charge with the declared targets still on the battlefield; the Leading Model the first
/// Model if its own is gone.
fn standingOf(exec: *Exec, resolution: *const ChargeResolution) Exec.Error!ChargeResolution {
    const reader = exec.reader();
    var targets: std.ArrayList(ids.UnitId) = .empty;
    for (resolution.declared) |target| {
        if (reader.onBattlefield(target)) try targets.append(exec.arena, target);
    }
    var standing = resolution.*;
    standing.targets = targets.items;
    if (standing.leader >= reader.unit(standing.unit).models.len) standing.leader = 0;
    return standing;
}

/// Where each nominated Model stands, by declared target; the targets are already checked.
fn nominatedPlaces(exec: *Exec, declared: Declared) Exec.Error![]const Point {
    const places = try exec.arena.alloc(Point, declared.nominated.len);
    for (places, declared.targets[0..places.len], declared.nominated) |*place, target, model| {
        place.* = exec.view().findUnit(target).?.models[model].position;
    }
    return places;
}

/// Takes the Charge off both stacks. A refused command discards this with the rest.
fn close(exec: *Exec) Exec.Error!ChargeResolution {
    const charge = try stack.answer(exec, .charge);
    assert(charge.stage == .moving);
    return charge;
}

const Arrival = struct {
    /// The Leading Model's way, start to end.
    path: []const Point,
    manual: []const Point = &.{},
    allocation: []const u16 = &.{},
};

fn arrive(
    exec: *Exec,
    staged: *const followers.Staged,
    charge: ChargeResolution,
    arrival: Arrival,
) Exec.Error!?Rejection {
    // Whatever the move opens (a Reaction Window to a Model destroyed, `move_ended`) lies
    // above this, and is answered before IMPACT.
    var arrived = charge;
    arrived.stage = .arrived;
    arrived.allocation = try exec.arena.dupe(u16, arrival.allocation);
    try stack.wait(exec, .{ .charge = arrived });
    const outcome = try followers.placeAll(exec, staged, .{
        .path = arrival.path,
        .rule = .{ .charge = charge.targets },
        .goal = .{ .charge = charge.targets },
        .manual = arrival.manual,
    });
    switch (outcome) {
        .placed => {},
        .rejected => |rejection| return rejection,
    }
    // A Fire Wall burn during the move cleared IMPACT on the stacked Charge, not on this copy.
    var now = charge;
    if (arrivedIndex(exec, charge.unit)) |index| {
        now.impact = exec.state.resolving[index].kind.charge.impact;
    }
    if (try allocationRefusal(exec, &now, arrival.allocation)) |refused| return refused;
    try followers.moveEnded(exec, charge.unit, charge.leader, .charge);
    return null;
}

/// A split of Impact Dice that cannot be, on the board the move left.
fn allocationRefusal(
    exec: *Exec,
    charge: *const ChargeResolution,
    allocation: []const u16,
) Exec.Error!?Rejection {
    if (!charge.impact) {
        for (allocation) |dice| if (dice > 0) return .target_illegal;
        return null;
    }
    const charged: impact.Charged = .{ .unit = charge.unit, .targets = charge.declared };
    return impact.allocationRefusal(exec, charged, allocation);
}

fn fail(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    try exec.emit(.{ .charge_failed = .{ .unit = unit } });
    try activation.endActivation(exec, unit);
}

/// Enemy ground Units on the battlefield, at least one, each once.
fn targetsLegal(exec: *const Exec, owner: ids.PlayerId, targets: []const ids.UnitId) bool {
    if (targets.len == 0) return false;
    const view = exec.view();
    for (targets, 0..) |id, index| {
        if (std.mem.findScalar(ids.UnitId, targets[0..index], id) != null) return false;
        const target = view.findUnit(id) orelse return false;
        if (target.owner == owner or !target.onBattlefield()) return false;
        const profile = content.unitProfile(view.rules_version, target.profile);
        if (scene.isFlying(profile)) return false;
    }
    return true;
}

/// None, or one Model of each target, which the targets are already known to be.
fn nominatedRefusal(view: *const GameView, declared: Declared) ?Rejection {
    if (declared.nominated.len == 0) return null;
    if (declared.nominated.len != declared.targets.len) return .target_illegal;
    for (declared.targets, declared.nominated) |target, model| {
        if (model >= view.findUnit(target).?.models.len) return .target_illegal;
    }
    return null;
}

/// The topmost Charge whose roll waits on `charge_rolled` windows.
fn waitingRoll(exec: *const Exec) ?usize {
    var index = exec.state.resolving.len;
    while (index > 0) {
        index -= 1;
        const kind = exec.state.resolving[index].kind;
        if (kind == .charge and kind.charge.stage == .rolled) return index;
    }
    return null;
}

const End = union(enum) {
    /// The Leading Model's way, start to end.
    path: []const Point,
    none,
    /// Too complex to search.
    too_complex,
};

/// The engine's own end (R-050), heading for the first target's nominated Model, else its
/// Model nearest the Leading Model.
fn findEnd(
    exec: *Exec,
    staged: *const followers.Staged,
    charge: *const ChargeResolution,
    distance: u32,
) Exec.Error!End {
    const start = staged.start();
    const found = geometry.charge_end.findChargeEnd(
        exec.arena,
        &staged.obstacles,
        start,
        distance,
        charge.targets,
        preferredEnd(exec, charge, start),
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooComplex => return .too_complex,
    };
    return if (found) |path| .{ .path = path.points } else .none;
}

fn preferredEnd(exec: *const Exec, charge: *const ChargeResolution, start: Point) Point {
    const first = charge.targets[0];
    const models = exec.view().findUnit(first).?.models;
    if (charge.nominated_at.len > 0) {
        const index = std.mem.findScalar(ids.UnitId, charge.declared, first).?;
        const place = charge.nominated_at[index];
        for (models) |model| {
            if (std.meta.eql(model.position, place)) return place;
        }
    }
    var prefer = models[0].position;
    for (models[1..]) |model| {
        const squared = geometry.int_math.distanceSquared(start, model.position);
        if (squared < geometry.int_math.distanceSquared(start, prefer)) prefer = model.position;
    }
    return prefer;
}

test {
    _ = @import("charge_test.zig");
}
