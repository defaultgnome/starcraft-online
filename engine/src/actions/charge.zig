//! The Charge Action (rules 8.7.7): `declare` names the targets and opens the Reaction Windows;
//! `resume` then rolls the Charge Roll Distance; the move is the charger's `charge_move` answer.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const characteristics = @import("../rules/characteristics.zig");
const content = @import("../content.zig");
const followers = @import("followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const movement = @import("movement.zig");
const owners = @import("../abilities/owner.zig");
const reactions = @import("../reactions.zig");
const scene = @import("../query/scene.zig");
const target_queries = @import("../query/targets.zig");
const Command = @import("../command.zig").Command;
const AbilityOwner = @import("../command.zig").AbilityOwner;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const TriggerKind = @import("../trigger.zig").TriggerKind;
const Point = geometry.Point;

/// Soft limit: Units one Charge may declare; more are refused.
const command_targets_max = 8;

/// A declared Charge until its move is made.
pub const ChargeResolution = struct {
    unit: ids.UnitId,
    /// In the Exec's arena; the first is the one the engine's own end heads for (R-050).
    targets: []const ids.UnitId,
    leader: ids.ModelIndex,
};

pub fn declare(exec: *Exec, declared: Command.DeclareCharge) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(declared.unit) orelse return .unit_not_found;
    if (!unit.onBattlefield()) return .unit_in_reserves;
    if (declared.leader >= unit.models.len) return .end_illegal;
    const reader = readerOf(exec);
    if (scene.isFlying(reader.profile(unit.id))) return .not_eligible_now;
    // Part 11: BURROWED comes off first, by an ability, or there is no Charge.
    if (unit.statuses.burrowed) return .not_eligible_now;
    if (reader.engaged(unit.id)) return .unit_engaged;
    const speed = characteristics.speed(&reader, unit.id) orelse return .not_eligible_now;
    if (declared.targets.len > command_targets_max) return .target_illegal;
    if (!targetsLegal(exec, unit.owner, declared.targets)) return .charge_targets_illegal;
    const resolution: ChargeResolution = .{
        .unit = unit.id,
        .targets = try exec.arena.dupe(ids.UnitId, declared.targets),
        .leader = declared.leader,
    };
    // R-089: a Charge that even a 6 could not complete is refused before anything is rolled.
    const staged = try followers.stage(exec, resolution.unit, resolution.leader, null);
    const furthest = target_queries.chargeDistance(speed, target_queries.charge_roll_max_inches);
    switch (try findEnd(exec, &staged, resolution.targets, furthest)) {
        .path => {},
        .none => return .charge_targets_illegal,
        .too_complex => return .path_blocked,
    }
    const charge: Event.ChargeDeclared = .{
        .unit = resolution.unit,
        .targets = resolution.targets,
    };
    try exec.emit(.{ .charge_declared = charge });
    try exec.pushResolution(.{ .charge = resolution });
    try reactions.offer(exec, .{ .charge_declared = charge });
    return null;
}

/// After the Reaction Windows: the roll, with the Speed as it is now (R-049).
pub fn @"resume"(exec: *Exec, resolution: *ChargeResolution) Exec.Error!void {
    const reader = readerOf(exec);
    // A Reaction may have destroyed the charger or a target.
    if (!reader.onBattlefield(resolution.unit)) return;
    var standing: std.ArrayList(ids.UnitId) = .empty;
    for (resolution.targets) |target| {
        if (reader.onBattlefield(target)) try standing.append(exec.arena, target);
    }
    var waiting = resolution.*;
    waiting.targets = standing.items;
    if (waiting.leader >= reader.unit(waiting.unit).models.len) waiting.leader = 0;
    const speed = characteristics.speed(&reader, waiting.unit) orelse 0;
    const player = reader.owner(waiting.unit);
    const rolled = try exec.rollD6(1, player, .charge, null);
    const distance = target_queries.chargeDistance(speed, rolled[0]);
    if (waiting.targets.len == 0) return fail(exec, waiting.unit);
    const staged = try followers.stage(exec, waiting.unit, waiting.leader, null);
    if (try findEnd(exec, &staged, waiting.targets, distance) != .path) {
        return fail(exec, waiting.unit);
    }
    try exec.pushResolution(.{ .charge = waiting });
    try exec.pushDecision(.{ .charge_move = .{
        .player = player,
        .unit = waiting.unit,
        .distance = distance,
    } });
}

pub fn move(exec: *Exec, charge_move: Command.ChargeMove) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.charge_move;
    const charge = try close(exec);
    const command: Command.UnitPath = .{
        .unit = charge.unit,
        .leader = charge.leader,
        .to = charge_move.to,
        .waypoints = charge_move.waypoints,
        .followers = charge_move.followers,
    };
    if (movement.pointsProblem(exec, command)) |rejection| return rejection;
    const staged = try followers.stage(exec, charge.unit, charge.leader, null);
    const rule: geometry.movement_rules.EndRule = .{ .charge = charge.targets };
    const path = switch (try movement.leaderPath(exec, &staged, command, rule, asked.distance)) {
        .path => |path| path,
        .rejected => |rejection| return rejection,
    };
    const obstacles = &staged.obstacles;
    if (!geometry.movement_rules.chargeEndpointLegal(obstacles, path, charge.targets)) {
        return .end_illegal;
    }
    return arrive(exec, &staged, charge, path, command.followers);
}

/// A timeout at `charge_move`: the engine's own end of the Charge.
pub fn moveDefault(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.charge_move;
    assert(asked.player == player);
    const charge = try close(exec);
    const staged = try followers.stage(exec, charge.unit, charge.leader, null);
    switch (try findEnd(exec, &staged, charge.targets, asked.distance)) {
        .path => |path| return arrive(exec, &staged, charge, path, &.{}),
        // `resume` found one on this same board.
        .none, .too_complex => unreachable,
    }
}

/// Takes the Charge off both stacks. A refused command discards this with the rest.
fn close(exec: *Exec) Exec.Error!ChargeResolution {
    const charge = exec.popResolution().kind.charge;
    try exec.popDecision();
    return charge;
}

fn arrive(
    exec: *Exec,
    staged: *const followers.Staged,
    charge: ChargeResolution,
    path: []const Point,
    manual: []const Point,
) Exec.Error!?Rejection {
    // The Charge is off the stacks: whatever the move opens (a Reaction Window to a Model
    // destroyed) lies above this, and resumes before the passives' HITS.
    const floor = exec.state.resolving.len;
    const outcome = try followers.placeAll(exec, staged, .{
        .path = path,
        .rule = .{ .charge = charge.targets },
        .goal = .{ .charge = charge.targets },
        .manual = manual,
    });
    switch (outcome) {
        .placed => {},
        .rejected => |rejection| return rejection,
    }
    try succeed(exec, charge, floor);
    return null;
}

/// The passives of the charger that act on a successful Charge, such as IMPACT.
fn succeed(exec: *Exec, charge: ChargeResolution, floor: usize) Exec.Error!void {
    const view = exec.view();
    const unit = view.findUnit(charge.unit).?;
    const player = unit.owner;
    const profile = content.unitProfile(view.rules_version, unit.profile);
    const owner: AbilityOwner = .{ .unit = charge.unit };
    for (profile.abilities) |text| try notify(exec, player, owner, text.id, charge, floor);
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        // `printed` knows whether the Unit took the upgrade.
        if (owners.printed(exec.view(), player, owner, text.id) == null) continue;
        try notify(exec, player, owner, text.id, charge, floor);
    }
}

fn notify(
    exec: *Exec,
    player: ids.PlayerId,
    owner: AbilityOwner,
    id: @FieldType(abilities.Occasion, "ability"),
    charge: ChargeResolution,
    floor: usize,
) Exec.Error!void {
    const written = abilities.ability(id);
    const on = written.on orelse return;
    if (std.mem.findScalar(TriggerKind, written.triggers, .charge_succeeded) == null) return;
    var ctx: Ctx = .{
        .exec = exec,
        .reader = readerOf(exec),
        .player = player,
        .ability = id,
        .resolving_floor = floor,
    };
    try on(&ctx, .{
        .player = player,
        .owner = owner,
        .ability = id,
        .trigger = .{ .charge_succeeded = .{ .unit = charge.unit, .targets = charge.targets } },
    });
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

const End = union(enum) {
    /// The Leading Model's way, start to end.
    path: []const Point,
    none,
    /// Too complex to search.
    too_complex,
};

/// The engine's own end (R-050), heading for the first target's Model nearest the Leading Model.
fn findEnd(
    exec: *Exec,
    staged: *const followers.Staged,
    targets: []const ids.UnitId,
    distance: u32,
) Exec.Error!End {
    const start = staged.start();
    const models = exec.view().findUnit(targets[0]).?.models;
    var prefer = models[0].position;
    for (models[1..]) |model| {
        const squared = geometry.int_math.distanceSquared(start, model.position);
        if (squared < geometry.int_math.distanceSquared(start, prefer)) prefer = model.position;
    }
    const found = geometry.charge_end.findChargeEnd(
        exec.arena,
        &staged.obstacles,
        start,
        distance,
        targets,
        prefer,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooComplex => return .too_complex,
    };
    return if (found) |path| .{ .path = path.points } else .none;
}

fn readerOf(exec: *Exec) Reader {
    return .{ .view = exec.view(), .arena = exec.arena };
}
