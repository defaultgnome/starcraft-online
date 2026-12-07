//! The Close Combat Attack Action, with Close Ranks (rules 8.8.1).
//!
//! `attack` checks the command and makes the optional Close Ranks. The attackers are declared
//! only when the Resolution resumes, from where the Models then stand: one Batch per weapon,
//! split into a pool per enemy Unit.

const std = @import("std");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const reactions = @import("../reactions.zig");
const sequence = @import("../attack/sequence.zig");
const followers = @import("followers.zig");
const movement = @import("movement.zig");
const command_file = @import("../command.zig");
const Command = command_file.Command;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Board = geometry.Board;
const Body = geometry.Body;
const Circle = geometry.Circle;
const Point = geometry.Point;
const Split = sequence.AttackSpec.Split;

/// Rules 8.8.1: how far the Leading Model may go in a Close Ranks, in 1/100 inch.
const close_ranks_distance_max = 300;

pub const CloseCombatResolution = struct {
    unit: ids.UnitId,
    /// A slot of the Unit's loadout.
    weapon: u8,
    /// The primary target: first pool, and the Surge Die.
    target: ids.UnitId,
    /// R-064: what a Model that could strike several Units strikes first.
    preferred: []const ids.UnitId,
    /// The Batches not yet declared; null until the attackers are.
    batches: ?[]const Batch = null,

    pub const Batch = struct {
        weapon: u8,
        pools: []const Split,
    };
};

/// The Models striking one enemy Unit.
const Struck = struct {
    target: ids.UnitId,
    models: []const ids.ModelIndex,
};

pub fn attack(exec: *Exec, command: Command.Attack) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(command.unit) orelse return .unit_not_found;
    if (!unit.onBattlefield()) return .unit_in_reserves;
    const engaged = try engagedEnemies(exec, command.unit);
    if (engaged.len == 0) return .unit_not_engaged;
    const carried = loadoutOf(exec, command.unit);
    if (command.weapon >= carried.count) return .weapon_wrong_phase;
    if (carried.weapons[command.weapon].weapon.phase != .combat) return .weapon_wrong_phase;
    if (command.targets.len > sequence.pool_count_max) return .target_illegal;
    if (!contains(engaged, command.target)) return .target_illegal;
    for (command.targets) |target| {
        if (!contains(engaged, target)) return .target_illegal;
    }
    // Pushed before the Close Ranks, so that anything it opens is answered first.
    try exec.pushResolution(.{ .close_combat = .{
        .unit = command.unit,
        .weapon = command.weapon,
        .target = command.target,
        .preferred = try exec.arena.dupe(ids.UnitId, command.targets),
    } });
    const path = command.close_ranks orelse return null;
    return closeRanks(exec, command.unit, path, engaged);
}

pub fn @"resume"(exec: *Exec, resolution: *CloseCombatResolution) Exec.Error!void {
    const reader = readerOf(exec);
    if (!reader.onBattlefield(resolution.unit)) return;
    // Part 11: a Unit still BURROWED does not attack.
    if (reader.hasStatus(resolution.unit, .burrowed)) return;
    const batches = resolution.batches orelse try declareAttackers(exec, resolution);
    for (batches, 1..) |batch, next| {
        const pools = try standing(exec, batch.pools);
        if (pools.len == 0) continue;
        var rest = resolution.*;
        rest.batches = batches[next..];
        if (next < batches.len) try exec.pushResolution(.{ .close_combat = rest });
        return declare(exec, resolution.unit, batch.weapon, pools);
    }
}

fn declare(exec: *Exec, unit: ids.UnitId, weapon: u8, pools: []const Split) Exec.Error!void {
    const spec: sequence.AttackSpec = .{
        .attacker = unit,
        .weapon = weapon,
        .target = pools[0].target,
        .phase = .combat,
        .acting_models = pools[0].acting_models,
        .long_range_models = 0,
        .pools_for = pools[1..],
        .casualty_rule = .engaged,
    };
    try sequence.start(exec, spec);
    try exec.emit(.{ .attack_declared = .{
        .unit = unit,
        .weapon = weapon,
        .target = spec.target,
        .spotter = null,
    } });
    const reader = readerOf(exec);
    if (try sequence.isInstant(&reader, spec)) return;
    try reactions.offer(exec, .{ .attack_declared = .{
        .unit = unit,
        .weapon = weapon,
        .target = spec.target,
    } });
}

/// The pools whose target an earlier Batch left on the battlefield.
fn standing(exec: *Exec, pools: []const Split) Exec.Error![]const Split {
    var left: std.ArrayList(Split) = .empty;
    for (pools) |pool| {
        if (readerOf(exec).onBattlefield(pool.target)) try left.append(exec.arena, pool);
    }
    return left.items;
}

/// One Combat weapon per Model, the chosen one where it has it, and its SIDEARMs besides.
fn declareAttackers(
    exec: *Exec,
    resolution: *const CloseCombatResolution,
) Exec.Error![]const CloseCombatResolution.Batch {
    const struck = try strikes(exec, resolution);
    const carried = loadoutOf(exec, resolution.unit);
    var batches: std.ArrayList(CloseCombatResolution.Batch) = .empty;
    // The chosen weapon's Batch first, then the others by slot.
    for (0..@as(usize, carried.count) + 1) |turn| {
        const slot: u8 = if (turn == 0) resolution.weapon else @intCast(turn - 1);
        if (turn > 0 and slot == resolution.weapon) continue;
        const pools = try poolsOf(exec, resolution, &carried, slot, struck);
        if (pools.len == 0) continue;
        try batches.append(exec.arena, .{ .weapon = slot, .pools = pools });
    }
    return batches.items;
}

fn poolsOf(
    exec: *Exec,
    resolution: *const CloseCombatResolution,
    carried: *const loadout.Loadout,
    slot: u8,
    struck: []const Struck,
) Exec.Error![]const Split {
    var pools: std.ArrayList(Split) = .empty;
    for (struck) |group| {
        var actors: std.ArrayList(Event.ModelRef) = .empty;
        for (group.models) |model| {
            if (!strikesWith(carried, model, slot, resolution.weapon)) continue;
            try actors.append(exec.arena, .{ .unit = resolution.unit, .model = model });
        }
        // Soft limit: further Units get no dice.
        if (actors.items.len == 0 or pools.items.len == sequence.pool_count_max) continue;
        try pools.append(exec.arena, .{
            .target = group.target,
            .acting_models = actors.items,
            .casualty_rule = .engaged,
        });
    }
    return pools.items;
}

fn strikesWith(carried: *const loadout.Loadout, model: ids.ModelIndex, slot: u8, chosen: u8) bool {
    const held = &carried.weapons[slot];
    if (held.weapon.phase != .combat or !hasModel(held, model)) return false;
    if (held.sidearm) return true;
    const wanted = &carried.weapons[chosen];
    if (!wanted.sidearm and hasModel(wanted, model)) return slot == chosen;
    // Without the chosen one: its first Combat weapon.
    for (carried.weapons[0..slot]) |*earlier| {
        if (earlier.weapon.phase != .combat or earlier.sidearm) continue;
        if (hasModel(earlier, model)) return false;
    }
    return true;
}

fn hasModel(slot: *const loadout.WeaponSlot, model: ids.ModelIndex) bool {
    return slot.carriers >> @intCast(model) & 1 == 1;
}

/// Which Models strike which Unit, the primary target's first (R-068).
fn strikes(exec: *Exec, resolution: *const CloseCombatResolution) Exec.Error![]const Struck {
    const board = readerOf(exec).loadBoard();
    const engaged = try engagedEnemies(exec, resolution.unit);
    const order = try preference(exec, resolution, engaged);
    const models = try exec.arena.alloc(std.ArrayList(ids.ModelIndex), order.len);
    @memset(models, .empty);
    for (board.bodies) |body| {
        if (body.unit != resolution.unit) continue;
        for (order, models) |target, *held| {
            if (!inRanks(board, body, target)) continue;
            try held.append(exec.arena, body.model);
            break;
        }
    }
    var found: std.ArrayList(Struck) = .empty;
    for (order, models) |target, held| {
        const place = if (target == resolution.target) 0 else found.items.len;
        try found.insert(exec.arena, place, .{ .target = target, .models = held.items });
    }
    return found.items;
}

/// R-064: the command's `targets`, then the primary target, then the rest by id.
fn preference(
    exec: *Exec,
    resolution: *const CloseCombatResolution,
    engaged: []const ids.UnitId,
) Exec.Error![]const ids.UnitId {
    var order: std.ArrayList(ids.UnitId) = .empty;
    const primary: []const ids.UnitId = &.{resolution.target};
    for ([_][]const ids.UnitId{ resolution.preferred, primary, engaged }) |list| {
        for (list) |target| {
            if (!contains(engaged, target) or contains(order.items, target)) continue;
            try order.append(exec.arena, target);
        }
    }
    return order.items;
}

/// Fighting Rank, or Supporting Rank behind a friend in it.
fn inRanks(board: *const Board, body: Body, target: ids.UnitId) bool {
    if (fighting(board, body, target)) return true;
    for (board.bodies) |friend| {
        if (friend.unit != body.unit or friend.model == body.model) continue;
        if (!geometry.inBaseContact(body.circle, friend.circle)) continue;
        if (fighting(board, friend, target)) return true;
    }
    return false;
}

fn fighting(board: *const Board, body: Body, target: ids.UnitId) bool {
    for (board.bodies) |enemy| {
        if (enemy.unit != target) continue;
        if (geometry.engagement.modelsEngaged(board, body, enemy)) return true;
    }
    return false;
}

/// The 3 inch move of step 1: no new Engagement, none lost, and Models in contact stay.
fn closeRanks(
    exec: *Exec,
    unit: ids.UnitId,
    path: command_file.LeaderPath,
    engaged: []const ids.UnitId,
) Exec.Error!?Rejection {
    const command: Command.UnitPath = .{
        .unit = unit,
        .to = path.to,
        .waypoints = path.waypoints,
        .leader = path.leader,
        .followers = path.followers,
    };
    if (path.leader >= exec.view().findUnit(unit).?.models.len) return .end_illegal;
    if (movement.pointsProblem(exec, command)) |rejection| return rejection;
    const staged = try followers.stage(exec, unit, path.leader, null);
    const board = staged.obstacles.board;
    var pinned: std.ArrayList(ids.ModelIndex) = .empty;
    for (board.bodies) |body| {
        if (body.unit != unit or !inContact(board, body.circle, engaged)) continue;
        // FAQ: a Model in contact is pinned, so it cannot lead.
        if (body.model == path.leader) return .end_illegal;
        try pinned.append(exec.arena, body.model);
    }
    // R-085.
    const radius = staged.obstacles.mover.radius;
    const before = gapTo(board, .{ .centre = staged.start(), .radius = radius }, engaged);
    const after = gapTo(board, .{ .centre = path.to, .radius = radius }, engaged);
    if (after >= before) return .end_illegal;
    const rule: geometry.movement_rules.EndRule = .{ .charge = engaged };
    const budget = close_ranks_distance_max;
    const route = switch (try movement.leaderPath(exec, &staged, command, rule, budget)) {
        .path => |route| route,
        .rejected => |rejection| return rejection,
    };
    if (path.followers.len > 0) {
        if (!handPlacementHolds(&staged, command, pinned.items, engaged)) return .end_illegal;
    }
    const outcome = try followers.placeAll(exec, &staged, .{
        .path = route,
        .rule = rule,
        .goal = .{ .close_ranks = .{ .engaged = engaged, .pinned = pinned.items } },
        .manual = path.followers,
    });
    return switch (outcome) {
        .placed => null,
        .rejected => |rejection| rejection,
    };
}

/// What `followers.placeAll` does not ask of hand placement: pinned Models stay where they are,
/// and every enemy Unit stays Engaged.
fn handPlacementHolds(
    staged: *const followers.Staged,
    command: Command.UnitPath,
    pinned: []const ids.ModelIndex,
    engaged: []const ids.UnitId,
) bool {
    const models = staged.unit.models;
    if (command.followers.len != models.len - 1) return false;
    for (pinned) |model| {
        const order = if (model < command.leader) model else model - 1;
        if (!std.meta.eql(command.followers[order], models[model].position)) return false;
    }
    const radius = staged.obstacles.mover.radius;
    const board = staged.obstacles.board;
    for (engaged) |enemy| {
        var held = baseEngages(board, .{ .centre = command.to, .radius = radius }, enemy);
        for (command.followers) |point| {
            if (baseEngages(board, .{ .centre = point, .radius = radius }, enemy)) held = true;
        }
        if (!held) return false;
    }
    return true;
}

fn baseEngages(board: *const Board, base: Circle, enemy: ids.UnitId) bool {
    for (board.bodies) |body| {
        if (body.unit != enemy) continue;
        if (geometry.engagement.withinEngagementRange(base, body.circle)) return true;
    }
    return false;
}

fn inContact(board: *const Board, base: Circle, enemies: []const ids.UnitId) bool {
    for (board.bodies) |body| {
        if (!contains(enemies, body.unit)) continue;
        if (geometry.inBaseContact(base, body.circle)) return true;
    }
    return false;
}

/// From the Base's edge to the nearest enemy Model's, in 1/100 inch.
fn gapTo(board: *const Board, base: Circle, enemies: []const ids.UnitId) i64 {
    var nearest: i64 = std.math.maxInt(i64);
    for (board.bodies) |body| {
        if (!contains(enemies, body.unit)) continue;
        const centres: Point = body.circle.centre;
        const between: i64 = geometry.int_math.lengthFloor(base.centre, centres);
        nearest = @min(nearest, between - base.radius - body.circle.radius);
    }
    return nearest;
}

/// Ascending by id.
fn engagedEnemies(exec: *Exec, unit: ids.UnitId) Exec.Error![]const ids.UnitId {
    const board = readerOf(exec).loadBoard();
    var found: [geometry.limits.board_model_count_max]ids.UnitId = undefined;
    const enemies = geometry.engagement.engagedEnemyUnits(board, unit, &found);
    const kept = try exec.arena.dupe(ids.UnitId, enemies);
    std.mem.sort(ids.UnitId, kept, {}, std.sort.asc(ids.UnitId));
    return kept;
}

fn loadoutOf(exec: *Exec, id: ids.UnitId) loadout.Loadout {
    const reader = readerOf(exec);
    const unit = reader.unit(id);
    return loadout.loadout(reader.profile(id), unit.upgrades, unit.modelCount());
}

fn contains(list: []const ids.UnitId, unit: ids.UnitId) bool {
    return std.mem.findScalar(ids.UnitId, list, unit) != null;
}

fn readerOf(exec: *Exec) Reader {
    return .{ .view = exec.view(), .arena = exec.arena };
}
