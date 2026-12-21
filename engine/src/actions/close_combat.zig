//! The Close Combat Attack Action, with Close Ranks (rules 8.8.1).
//!
//! `attack` checks the command and makes the optional Close Ranks. The attackers are declared
//! only when the Resolution resumes, from where the Models then stand: one Batch per weapon,
//! split into a pool per enemy Unit.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const data = @import("data");
const first_weapon = @import("../attack/first_weapon.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const reactions = @import("../reactions.zig");
const stack = @import("../decision_stack.zig");
const sequence = @import("../attack/sequence.zig");
const followers = @import("followers.zig");
const movement = @import("movement.zig");
const scene = @import("../query/scene.zig");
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
const targeting = @import("../attack/targeting.zig");
const TargetOption = @import("../attack/targeting.zig").TargetOption;
const Split = sequence.AttackSpec.Split;

const log = std.log.scoped(.close_combat);

/// Rules 8.8.1: how far the Leading Model may go in a Close Ranks, in 1/100 inch.
pub const close_ranks_distance_max = 300;

pub const CloseCombatResolution = struct {
    unit: ids.UnitId,
    /// The chosen weapon's id, not its slot: an upgrade lost with its Model moves later slots
    /// down. Null when the command named none the Unit has.
    weapon: ?data.WeaponId,
    /// The primary target: first pool, and the Surge Die.
    target: ids.UnitId,
    /// R-064: what a Model that could strike several Units strikes first.
    preferred: []const ids.UnitId,
    /// The Models that strike with a Flamer Template where their weapon has one (R-209).
    flamers: []const ids.ModelIndex = &.{},
    /// The Batches not yet declared; null until the attackers are.
    batches: ?[]const Batch = null,

    pub const Batch = struct {
        weapon: data.WeaponId,
        pools: []const Split,
    };
};

pub fn attack(exec: *Exec, command: Command.Attack) Exec.Error!?Rejection {
    // R-129: only a Ranged Attack is declared with a Reaction.
    if (command.uses != null) return .not_eligible_now;
    const unit = exec.view().findUnit(command.unit) orelse return .unit_not_found;
    if (!unit.onBattlefield()) return .unit_in_reserves;
    const engaged = try engagedEnemies(exec, command.unit);
    if (engaged.len == 0) return .unit_not_engaged;
    const carried = exec.reader().loadout(command.unit);
    // A Unit with nothing to strike with still Activates: it only may Close Ranks.
    if (carried.armed(.combat)) {
        if (weaponProblem(&carried, command.weapon)) |rejection| return rejection;
    }
    // Part 11, SIEGE MODE.
    if (carried.siege_mode and command.close_ranks != null) return .not_eligible_now;
    if (command.targets.len > sequence.pool_count_max) return .target_illegal;
    if (!contains(engaged, command.target)) return .target_illegal;
    for (command.targets) |target| {
        if (!contains(engaged, target)) return .target_illegal;
    }
    // Pushed before the Close Ranks, so that anything it opens is answered first.
    try stack.wait(exec, .{ .close_combat = .{
        .unit = command.unit,
        .weapon = idOf(&carried, command.weapon),
        .target = command.target,
        .preferred = try exec.arena.dupe(ids.UnitId, command.targets),
        .flamers = try exec.arena.dupe(ids.ModelIndex, command.flamers),
    } });
    const path = command.close_ranks orelse return null;
    return closeRanks(exec, command.unit, path, engaged);
}

pub fn @"resume"(exec: *Exec, resolution: *CloseCombatResolution) Exec.Error!void {
    const reader = exec.reader();
    if (!reader.onBattlefield(resolution.unit)) return;
    // Part 11: a Unit still BURROWED does not attack.
    if (reader.hasStatus(resolution.unit, .burrowed)) return;
    if (!exec.reader().loadout(resolution.unit).armed(.combat)) return;
    const batches = resolution.batches orelse try declareAttackers(exec, resolution);
    const carried = exec.reader().loadout(resolution.unit);
    for (batches, 1..) |batch, next| {
        // A weapon lost with its Specialist makes no Batch.
        const slot = carried.slotOf(batch.weapon) orelse continue;
        const pools = try standing(exec, batch.pools);
        if (pools.len == 0) continue;
        var rest = resolution.*;
        rest.batches = batches[next..];
        if (next < batches.len) try stack.wait(exec, .{ .close_combat = rest });
        return declare(exec, resolution.unit, slot, pools, resolution.flamers);
    }
}

/// A Close Combat Attack outside an Action (Proximity Detonation, Explosive Charge): every Model
/// strikes `target`, in base contact or not. Casualties are the Engaged Models first where the
/// two Units are Engaged, else any Model (R-214).
pub fn strikeAt(exec: *Exec, unit: ids.UnitId, target: ids.UnitId) Exec.Error!?Rejection {
    const reader = exec.reader();
    if (!reader.onBattlefield(unit) or !reader.onBattlefield(target)) return .target_illegal;
    const carried = reader.loadout(unit);
    const slot = firstUsableWeapon(exec, unit);
    if (weaponProblem(&carried, slot)) |why| return why;
    const engaged = try engagedEnemies(exec, unit);
    const actors = try exec.arena.alloc(Event.ModelRef, exec.view().findUnit(unit).?.models.len);
    for (actors, 0..) |*actor, model| actor.* = .{ .unit = unit, .model = @intCast(model) };
    const split: Split = .{
        .target = target,
        .acting_models = actors,
        .casualty_rule = if (contains(engaged, target)) .engaged else .any,
    };
    try declare(exec, unit, slot, &.{split}, &.{});
    return null;
}

/// A Combat weapon the Unit may use now (`Loadout.usableNow`).
fn usable(carried: *const loadout.Loadout, slot: *const loadout.WeaponSlot) bool {
    return slot.weapon.phase == .combat and carried.usableNow(slot);
}

/// The first weapon the rules accept for an attack now, else 0 (a Unit that cannot strike
/// attacks only to Close Ranks, and the weapon index is ignored).
pub fn firstUsableWeapon(exec: *Exec, id: ids.UnitId) u8 {
    const carried = exec.reader().loadout(id);
    for (0..carried.count) |index| {
        if (weaponProblem(&carried, @intCast(index)) == null) return @intCast(index);
    }
    return 0;
}

fn weaponProblem(carried: *const loadout.Loadout, weapon: u8) ?Rejection {
    if (weapon >= carried.count) return .weapon_wrong_phase;
    const slot = &carried.weapons[weapon];
    if (slot.weapon.phase != .combat) return .weapon_wrong_phase;
    return if (usable(carried, slot)) null else .weapon_needs_siege_mode;
}

fn idOf(carried: *const loadout.Loadout, slot: u8) ?data.WeaponId {
    return if (slot < carried.count) carried.weapons[slot].weapon.id else null;
}

fn declare(
    exec: *Exec,
    unit: ids.UnitId,
    weapon: u8,
    pools: []const Split,
    flamers: []const ids.ModelIndex,
) Exec.Error!void {
    assert(pools.len > 0);
    assert(pools.len <= sequence.pool_count_max);
    const carried = exec.reader().loadout(unit);
    assert(weapon < carried.count);
    const id = carried.weapons[weapon].weapon.id;
    const targets = try exec.arena.alloc(ids.UnitId, pools.len);
    for (pools, targets) |pool, *target| target.* = pool.target;
    const reader = exec.reader();
    const slot = &carried.weapons[weapon];
    const spent = try first_weapon.of(&reader, unit, slot, targets);
    var spec: sequence.AttackSpec = .{
        .attacker = unit,
        .weapon = id,
        .target = pools[0].target,
        .phase = .combat,
        .acting_models = pools[0].acting_models,
        .long_range_models = 0,
        .pools_for = pools[1..],
        .casualty_rule = pools[0].casualty_rule,
        .keywords = spent.kept.keywords,
        .changes = spent.kept.changes,
    };
    // A Flamer Template the weapon does not give, or that reaches nothing, is not used.
    var flaming: std.ArrayList(ids.ModelIndex) = .empty;
    for (flamers) |model| {
        if (targeting.poolTargetOf(spec, model) != null) try flaming.append(exec.arena, model);
    }
    if (flaming.items.len > 0) {
        const acting = pools[0].acting_models;
        const items = flaming.items;
        const flamed = try targeting.flamerSpec(
            &reader,
            spec,
            items,
            null,
            0,
            acting,
            .engaged,
            true,
        );
        if (flamed == .spec) spec = flamed.spec;
    }
    try sequence.start(exec, spec);
    try exec.emit(.{ .attack_declared = .{
        .unit = unit,
        .weapon = weapon,
        .target = spec.target,
        .spotter = null,
    } });
    try spent.apply(exec);
    try offerDeclared(exec, spec);
}

/// R-135: `attack_declared` for each target the Batch is split between, the primary's first, so the
/// Reaction Windows are asked in that order. INSTANT is judged against each target.
fn offerDeclared(
    exec: *Exec,
    spec: sequence.AttackSpec,
) Exec.Error!void {
    const reader = exec.reader();
    var against = spec;
    for (0..spec.pools_for.len + 1) |index| {
        if (index > 0) against.target = spec.pools_for[index - 1].target;
        if (try sequence.isInstant(&reader, against)) continue;
        try reactions.offer(exec, .{ .attack_declared = .{
            .unit = spec.attacker.?,
            .weapon = spec.weapon.?,
            .target = against.target,
        } });
    }
}

/// The pools whose target an earlier Batch left on the battlefield.
fn standing(exec: *Exec, pools: []const Split) Exec.Error![]const Split {
    var left: std.ArrayList(Split) = .empty;
    for (pools) |pool| {
        if (exec.reader().onBattlefield(pool.target)) try left.append(exec.arena, pool);
    }
    return left.items;
}

/// One Combat weapon per Model, the chosen one where it has it, and its SIDEARMs besides.
fn declareAttackers(
    exec: *Exec,
    resolution: *const CloseCombatResolution,
) Exec.Error![]const CloseCombatResolution.Batch {
    const board = exec.reader().loadBoard();
    const engaged = try engagedEnemies(exec, resolution.unit);
    const order = try preference(exec, resolution, engaged);
    const carried = exec.reader().loadout(resolution.unit);
    // A chosen weapon lost with its Specialist: each Model falls back on its first.
    const chosen = chosenSlot(&carried, resolution.weapon);
    assert(chosen < carried.count);
    var batches: std.ArrayList(CloseCombatResolution.Batch) = .empty;
    // The chosen weapon's Batch first, then the others by slot.
    for (0..@as(usize, carried.count) + 1) |turn| {
        const slot: u8 = if (turn == 0) chosen else @intCast(turn - 1);
        if (turn > 0 and slot == chosen) continue;
        const strikers = try strikersWith(exec, resolution.unit, &carried, slot, chosen, board);
        const pools = try poolsOf(exec, resolution, board, order, strikers);
        if (pools.len == 0) continue;
        const id = carried.weapons[slot].weapon.id;
        try batches.append(exec.arena, .{ .weapon = id, .pools = pools });
    }
    return batches.items;
}

/// The chosen weapon where the Unit may strike with it, else its first that it may. One it may
/// strike with must exist.
fn chosenSlot(carried: *const loadout.Loadout, named: ?data.WeaponId) u8 {
    if (named) |id| {
        if (carried.slotOf(id)) |slot| {
            if (usable(carried, &carried.weapons[slot])) return slot;
        }
    }
    for (carried.weapons[0..carried.count], 0..) |*slot, index| {
        if (slot.carriers != 0 and usable(carried, slot)) return @intCast(index);
    }
    unreachable;
}

/// The Models that strike with this slot.
fn strikersWith(
    exec: *Exec,
    unit: ids.UnitId,
    carried: *const loadout.Loadout,
    slot: u8,
    chosen: u8,
    board: *const Board,
) Exec.Error![]const Body {
    var found: std.ArrayList(Body) = .empty;
    for (board.bodies) |body| {
        if (body.unit != unit) continue;
        if (!strikesWith(carried, body.model, slot, chosen)) continue;
        try found.append(exec.arena, body);
    }
    return found.items;
}

/// Each Model strikes the first Unit in `order` it can (R-064), except that one goes to the
/// primary target where the ordering would leave it none, so that it keeps the Surge Die
/// (rules 8.8.1 step 4). A weapon whose Models cannot reach the primary target at all gives the
/// die to its first pool.
fn poolsOf(
    exec: *Exec,
    resolution: *const CloseCombatResolution,
    board: *const Board,
    order: []const ids.UnitId,
    strikers: []const Body,
) Exec.Error![]const Split {
    const chosen = try exec.arena.alloc(?ids.UnitId, strikers.len);
    var primary_struck = false;
    for (strikers, chosen) |body, *target| {
        target.* = for (order) |enemy| {
            if (inRanks(board, body, enemy)) break enemy;
        } else null;
        if (target.* == resolution.target) primary_struck = true;
    }
    if (!primary_struck) {
        for (strikers, chosen) |body, *target| {
            if (!inRanks(board, body, resolution.target)) continue;
            target.* = resolution.target;
            break;
        }
    }
    var pools: std.ArrayList(Split) = .empty;
    for (order) |enemy| {
        var actors: std.ArrayList(Event.ModelRef) = .empty;
        for (strikers, chosen) |body, target| {
            if (target != enemy) continue;
            try actors.append(exec.arena, .{ .unit = resolution.unit, .model = body.model });
        }
        if (actors.items.len == 0) continue;
        // R-068: the primary target's pool is the first.
        const place = if (enemy == resolution.target) 0 else pools.items.len;
        try pools.insert(exec.arena, place, .{
            .target = enemy,
            .acting_models = actors.items,
            .casualty_rule = .engaged,
        });
    }
    if (pools.items.len <= sequence.pool_count_max) return pools.items;
    // Soft limit: further Units get no dice.
    log.warn("{d} Units struck, only {d} pools", .{ pools.items.len, sequence.pool_count_max });
    return pools.items[0..sequence.pool_count_max];
}

pub fn strikesWith(
    carried: *const loadout.Loadout,
    model: ids.ModelIndex,
    slot: u8,
    chosen: u8,
) bool {
    const held = &carried.weapons[slot];
    if (!usable(carried, held) or !hasModel(held, model)) return false;
    if (held.sidearm) return true;
    const wanted = &carried.weapons[chosen];
    const preferred = usable(carried, wanted) and !wanted.sidearm and hasModel(wanted, model);
    if (preferred) return slot == chosen;
    // Without the chosen one: its first Combat weapon.
    for (carried.weapons[0..slot]) |*earlier| {
        if (!usable(carried, earlier) or earlier.sidearm) continue;
        if (hasModel(earlier, model)) return false;
    }
    return true;
}

fn hasModel(slot: *const loadout.WeaponSlot, model: ids.ModelIndex) bool {
    return slot.carriers >> @intCast(model) & 1 == 1;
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

/// Attack Dice `weapon` would roll against each Unit `unit` is Engaged with, were it the primary
/// target (its pool is first, so it takes every striker in its ranks). That is this weapon's Batch
/// alone: its SIDEARMs and other weapons' Batches are not counted. For previews; none for a
/// weapon the Unit may not strike with now.
pub fn strikeOptions(
    reader: *const Reader,
    unit: ids.UnitId,
    weapon: u8,
) std.mem.Allocator.Error![]const TargetOption {
    const carried = reader.loadout(unit);
    if (weapon >= carried.count or !usable(&carried, &carried.weapons[weapon])) return &.{};
    const board = reader.loadBoard();
    var seen: [geometry.limits.unit_count_max]ids.UnitId = undefined;
    const enemies = geometry.engagement.engagedEnemyUnits(board, unit, &seen);
    var found: std.ArrayList(TargetOption) = .empty;
    for (enemies) |enemy| {
        var actors: std.ArrayList(Event.ModelRef) = .empty;
        for (board.bodies) |body| {
            if (body.unit != unit or !inRanks(board, body, enemy)) continue;
            if (!strikesWith(&carried, body.model, weapon, weapon)) continue;
            try actors.append(reader.arena, .{ .unit = unit, .model = body.model });
        }
        const slot = &carried.weapons[weapon];
        const spent = try first_weapon.of(reader, unit, slot, &.{enemy});
        const dice = try sequence.attackDice(reader, .{
            .attacker = unit,
            .weapon = carried.weapons[weapon].weapon.id,
            .target = enemy,
            .phase = .combat,
            .acting_models = actors.items,
            .long_range_models = 0,
            .casualty_rule = .engaged,
            .keywords = spent.kept.keywords,
            .changes = spent.kept.changes,
        });
        try found.append(reader.arena, .{
            .unit = enemy,
            .dice = dice,
            .acting = try targeting.modelsOfRefs(reader.arena, actors.items),
        });
    }
    std.mem.sort(TargetOption, found.items, {}, byUnit);
    return found.items;
}

fn byUnit(_: void, a: TargetOption, b: TargetOption) bool {
    return a.unit < b.unit;
}

/// Fighting Rank, or for a Model that fights nothing itself, Supporting Rank behind a friend.
pub fn inRanks(board: *const Board, body: Body, target: ids.UnitId) bool {
    if (fighting(board, body, target)) return true;
    for (board.bodies) |enemy| {
        if (enemy.owner == body.owner) continue;
        if (geometry.engagement.modelsEngaged(board, body, enemy)) return false;
    }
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
    assert(engaged.len > 0);
    const command: Command.UnitPath = .{
        .unit = unit,
        .to = path.to,
        .waypoints = path.waypoints,
        .leader = path.leader,
        .followers = path.followers,
        .facing = path.facing,
        .follower_facings = path.follower_facings,
    };
    if (path.leader >= exec.view().findUnit(unit).?.models.len) return .end_illegal;
    if (movement.pointsProblem(exec, command)) |rejection| return rejection;
    // Before any distance is taken: the geometry only takes points on the battlefield.
    for (path.followers) |point| {
        if (!scene.onBattlefield(&exec.view().map, point)) return .end_illegal;
    }
    const unmoved = try followers.stage(exec, unit, path.leader, null);
    const staged = unmoved.turned(path.facing, path.follower_facings);
    const board = staged.obstacles.board;
    const pinned = try pinnedModels(exec.arena, board, unit, engaged);
    // FAQ: a Model in contact is pinned, so it cannot lead.
    if (std.mem.findScalar(ids.ModelIndex, pinned, path.leader) != null) return .end_illegal;
    // R-085, as the Unit stands, so that turning alone neither passes nor fails it.
    const mover = unmoved.obstacles.mover;
    if (!closesIn(board, mover, staged.start(), path.to, engaged)) return .end_illegal;
    const rule: geometry.movement_rules.EndRule = .{ .charge = engaged };
    const budget = close_ranks_distance_max;
    const route = switch (try movement.leaderPath(exec, &staged, command, rule, budget)) {
        .path => |route| route,
        .rejected => |rejection| return rejection,
    };
    if (path.followers.len > 0) {
        const holds = handPlacementHolds(&staged, route, command, pinned, engaged);
        if (!holds) return .end_illegal;
    }
    const outcome = try followers.placeAll(exec, &staged, .{
        .path = route,
        .rule = rule,
        .goal = .{ .close_ranks = .{ .engaged = engaged, .pinned = pinned } },
        .manual = path.followers,
    });
    return switch (outcome) {
        .placed => null,
        .rejected => |rejection| rejection,
    };
}

/// The Models of `unit` in Base contact with an `engaged` Unit, which a Close Ranks leaves.
pub fn pinnedModels(
    arena: std.mem.Allocator,
    board: *const Board,
    unit: ids.UnitId,
    engaged: []const ids.UnitId,
) std.mem.Allocator.Error![]const ids.ModelIndex {
    var pinned: std.ArrayList(ids.ModelIndex) = .empty;
    for (board.bodies) |body| {
        if (body.unit != unit or !inContact(board, body.circle, engaged)) continue;
        try pinned.append(arena, body.model);
    }
    return pinned.items;
}

/// Whether any Model of `unit` may lead a Close Ranks. Allocates nothing, for `legalActions`.
pub fn hasUnpinned(board: *const Board, unit: ids.UnitId) bool {
    var found: [geometry.limits.unit_count_max]ids.UnitId = undefined;
    const engaged = geometry.engagement.engagedEnemyUnits(board, unit, &found);
    for (board.bodies) |body| {
        if (body.unit == unit and !inContact(board, body.circle, engaged)) return true;
    }
    return false;
}

/// R-085: whether the Leading Model's `to` is closer to an `engaged` Model than its `start`.
pub fn closesIn(
    board: *const Board,
    mover: geometry.obstacles.Mover,
    start: Point,
    to: Point,
    engaged: []const ids.UnitId,
) bool {
    const before = gapTo(board, mover.at(start), engaged);
    return gapTo(board, mover.at(to), engaged).closerThan(before);
}

/// What `followers.placeAll` does not ask of hand placement: pinned Models stay where they are,
/// and every enemy Unit stays Engaged on the board the Leading Model's path leaves.
fn handPlacementHolds(
    staged: *const followers.Staged,
    route: []const Point,
    command: Command.UnitPath,
    pinned: []const ids.ModelIndex,
    engaged: []const ids.UnitId,
) bool {
    const models = staged.unit.models;
    if (command.followers.len != models.len - 1) return false;
    for (pinned) |model| {
        assert(model != command.leader);
        const order = if (model < command.leader) model else model - 1;
        if (!std.meta.eql(command.followers[order], models[model].position)) return false;
    }
    const mover = staged.obstacles.mover;
    const after = geometry.movement_rules.boardAfterPath(staged.obstacles.board, mover, route);
    for (engaged) |enemy| {
        var held = endEngages(&after, mover, command.to, enemy);
        for (command.followers) |point| {
            if (endEngages(&after, mover, point, enemy)) held = true;
        }
        if (!held) return false;
    }
    return true;
}

/// Whether a Model of the moving Unit set at `end` is Engaged with `enemy`.
fn endEngages(
    board: *const Board,
    mover: geometry.obstacles.Mover,
    end: Point,
    enemy: ids.UnitId,
) bool {
    return fighting(board, .{
        .unit = mover.unit,
        .owner = mover.owner,
        // Engagement does not ask which Model.
        .model = 0,
        .circle = mover.at(end),
        .size = mover.size,
        .flying = mover.flying,
        .decoy = mover.decoy,
    }, enemy);
}

fn inContact(board: *const Board, base: Circle, enemies: []const ids.UnitId) bool {
    for (board.bodies) |body| {
        if (!contains(enemies, body.unit)) continue;
        if (geometry.inBaseContact(base, body.circle)) return true;
    }
    return false;
}

/// The gap from a Base's edge to an enemy Model's: the squared distance between centres, less
/// both radii. Two gaps are compared by squares, not by floored roots (R-085).
const Gap = struct {
    centres_squared: i64,
    radii: i64,

    const none: Gap = .{ .centres_squared = std.math.maxInt(i64), .radii = 0 };

    /// sqrt(a) - r_a < sqrt(b) - r_b, exactly.
    fn closerThan(gap: Gap, other: Gap) bool {
        return rootLess(gap.centres_squared, other.centres_squared, gap.radii - other.radii);
    }
};

/// Whether sqrt(a) - sqrt(b) < shift, by squares alone.
fn rootLess(a: i64, b: i64, shift: i64) bool {
    const wide_a: i128 = a;
    const wide_b: i128 = b;
    if (shift > 0) {
        // sqrt(a) < sqrt(b) + shift: the right side is positive.
        const left = wide_a - wide_b - @as(i128, shift) * shift;
        if (left < 0) return true;
        return left * left < 4 * @as(i128, shift) * shift * wide_b;
    }
    // sqrt(a) + s < sqrt(b), s >= 0.
    const s: i128 = -@as(i128, shift);
    const left = wide_b - wide_a - s * s;
    if (left < 0) return false;
    return left * left > 4 * s * s * wide_a;
}

/// The gap from the Base to the nearest enemy Model.
fn gapTo(board: *const Board, base: Circle, enemies: []const ids.UnitId) Gap {
    var nearest: Gap = .none;
    // One measure for every body, or the gaps could not be compared.
    var round = base.half_spine == 0;
    for (board.bodies) |body| {
        if (contains(enemies, body.unit) and body.circle.half_spine != 0) round = false;
    }
    for (board.bodies) |body| {
        if (!contains(enemies, body.unit)) continue;
        const gap: Gap = if (round) .{
            .centres_squared = geometry.int_math.distanceSquared(base.centre, body.circle.centre),
            .radii = @as(i64, base.radius) + body.circle.radius,
        } else flat: {
            // ponytail: a turned Base has no one radius; its floored edge distance stands in.
            const floored: i64 = geometry.shapes.edgeDistanceFloor(base, body.circle);
            break :flat .{ .centres_squared = floored * floored, .radii = 0 };
        };
        if (gap.closerThan(nearest)) nearest = gap;
    }
    return nearest;
}

test "the gap to an enemy is measured from a turned oval's edge (R-085)" {
    const battlefield: @import("../battlefield.zig").Battlefield = .{
        .width = 5400,
        .height = 3600,
        .terrain = &.{},
    };
    const enemy: Body = .{
        .unit = 2,
        .owner = 1,
        .model = 0,
        .circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = 63 },
        .size = 2,
        .flying = false,
    };
    const board: Board = .init(&battlefield, geometry.allPresent(0), &.{enemy});
    const shape: geometry.Base = .{ .oval = .{ .radius = 40, .half_spine = 100 } };
    const centre: Point = .{ .x = 1300, .y = 1000 };
    const along = gapTo(&board, shape.at(centre, 0), &.{2});
    const across = gapTo(&board, shape.at(centre, 16), &.{2});
    // 300 between centres: less the tip (140) or the width (40), and the enemy's 63.
    try std.testing.expect(along.closerThan(across));
    try std.testing.expectEqual(97 * 97, along.centres_squared);
    try std.testing.expectEqual(197 * 197, across.centres_squared);
}

test "gaps are compared exactly, not by floored roots" {
    const Case = struct { a: Gap, b: Gap, a_closer: bool, b_closer: bool };
    const cases = [_]Case{
        // Roots 100.4 and 100.6 both floor to 100 (R-085).
        .{ .a = gapOf(10080, 0), .b = gapOf(10120, 0), .a_closer = true, .b_closer = false },
        // Equal distances and radii: neither is closer.
        .{ .a = gapOf(10000, 5), .b = gapOf(10000, 5), .a_closer = false, .b_closer = false },
        // Larger radius, same centres: a smaller gap.
        .{ .a = gapOf(10120, 1), .b = gapOf(10120, 0), .a_closer = true, .b_closer = false },
        // Exactly equal gaps, 100 - 0 and 110 - 10: neither is closer.
        .{ .a = gapOf(10000, 0), .b = gapOf(12100, 10), .a_closer = false, .b_closer = false },
        // 120 - 30 against 100 - 0, shift > 0 one way and < 0 the other.
        .{ .a = gapOf(14400, 30), .b = gapOf(10000, 0), .a_closer = true, .b_closer = false },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.a_closer, case.a.closerThan(case.b));
        try std.testing.expectEqual(case.b_closer, case.b.closerThan(case.a));
    }
}

fn gapOf(centres_squared: i64, radii: i64) Gap {
    return .{ .centres_squared = centres_squared, .radii = radii };
}

fn engagedEnemies(exec: *Exec, unit: ids.UnitId) Exec.Error![]const ids.UnitId {
    return engagedUnits(exec.arena, exec.reader().loadBoard(), unit);
}

/// The enemy Units `unit` is Engaged with, ascending by id.
pub fn engagedUnits(
    arena: std.mem.Allocator,
    board: *const Board,
    unit: ids.UnitId,
) std.mem.Allocator.Error![]const ids.UnitId {
    var found: [geometry.limits.unit_count_max]ids.UnitId = undefined;
    const enemies = geometry.engagement.engagedEnemyUnits(board, unit, &found);
    const kept = try arena.dupe(ids.UnitId, enemies);
    std.mem.sort(ids.UnitId, kept, {}, std.sort.asc(ids.UnitId));
    return kept;
}

fn contains(list: []const ids.UnitId, unit: ids.UnitId) bool {
    return std.mem.findScalar(ids.UnitId, list, unit) != null;
}

const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;

fn testModel(x: i32, y: i32) Model {
    return .{
        .position = .{ .x = x, .y = y },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    };
}

test "the chosen weapon survives a Specialist being lost before the attackers are declared" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var marines: Unit = .{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
        .upgrades = &.{ .agg_12, .bayonet },
    };
    var enemy: Unit = .{
        .id = 2,
        .owner = 1,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{ marines, enemy },
    }, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    marines.deployed = true;
    marines.models = &.{ testModel(1000, 1000), testModel(1130, 1000) };
    enemy.deployed = true;
    enemy.models = &.{testModel(1000, 1150)};
    try exec.emit(.{ .unit_deployed = marines });
    try exec.emit(.{ .unit_deployed = enemy });
    // Slot 3 is the Bayonet while the AGG-12 holds slot 2.
    const sent: Command.Attack = .{ .unit = 1, .target = 2, .weapon = 3 };
    try std.testing.expectEqual(null, try attack(&exec, sent));
    try exec.emit(.{ .model_removed = .{ .unit = 1, .model = 1 } });
    var waiting = stack.next(&exec).?.kind.close_combat;
    try @"resume"(&exec, &waiting);
    const declared = exec.events.items[exec.events.items.len - 1].attack_declared;
    try std.testing.expectEqual(2, declared.weapon);
}

test "Models strike with their Combat weapon when the chosen one is gone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var marine: Unit = .{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
    };
    var enemy: Unit = .{
        .id = 2,
        .owner = 1,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{ marine, enemy },
    }, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    marine.deployed = true;
    marine.models = &.{testModel(1000, 1000)};
    enemy.deployed = true;
    enemy.models = &.{testModel(1000, 1150)};
    try exec.emit(.{ .unit_deployed = marine });
    try exec.emit(.{ .unit_deployed = enemy });
    const sent: Command.Attack = .{ .unit = 1, .target = 2, .weapon = 1 };
    try std.testing.expectEqual(null, try attack(&exec, sent));
    var waiting = stack.next(&exec).?.kind.close_combat;
    // A weapon the Unit no longer has; its first slot is an Assault weapon.
    waiting.weapon = .bayonet;
    try @"resume"(&exec, &waiting);
    const declared = exec.events.items[exec.events.items.len - 1];
    try std.testing.expect(declared == .attack_declared);
    try std.testing.expectEqual(1, declared.attack_declared.weapon);
}

test "a chosen weapon the Unit cannot strike with gives way to one it can" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const carried = loadout.loadout(
        @import("../content.zig").unitProfile(.current, .marine),
        &.{},
        1,
    );
    try std.testing.expectEqual(.assault, carried.weapons[0].weapon.phase);
    try std.testing.expectEqual(1, chosenSlot(&carried, carried.weapons[0].weapon.id));
}

/// INSTANT against Unit 2 alone, which no printed ability gives a Close Combat Weapon.
fn instantAgainstTwo(id: @import("data").AbilityId) abilities.Ability {
    if (id != .stimpack) return abilities.ability(id);
    return .{ .kind = .passive, .answer = answerInstantAgainstTwo };
}

fn answerInstantAgainstTwo(
    _: *const Reader,
    _: abilities.Holder,
    question: *@import("../rules/question.zig").Question,
) void {
    if (question.* != .weapon or question.weapon.target != 2) return;
    question.weapon.addKeyword(.instant);
}

test "an attack INSTANT against one target still offers the other its Reaction" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var units: [3]Unit = undefined;
    for (&units, 0..) |*unit, index| unit.* = .{
        .id = @intCast(index + 1),
        .owner = if (index == 0) 0 else 1,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
    }, .current, 42);
    state.public.phase = .combat;
    state.public.players[1].cards = &.{.{ .card = .{ .faction = .zagaras_swarm } }};
    var exec = Exec.init(arena.allocator(), &state);
    for (&units, [_]i32{ 1000, 850, 1150 }) |*unit, x| {
        unit.deployed = true;
        unit.models = try arena.allocator().dupe(Model, &.{testModel(x, 1000)});
        try exec.emit(.{ .unit_deployed = unit.* });
    }
    try exec.emit(.{ .effect_added = .{
        .unit = 1,
        .effect = .{ .source = .stimpack, .kind = .{ .ability_defined = .{ 0, 0 } } },
    } });
    state.lookup = &instantAgainstTwo;
    const carried = exec.reader().loadout(1);
    try offerDeclared(&exec, .{
        .attacker = 1,
        .weapon = carried.weapons[1].weapon.id,
        .target = 2,
        .phase = .combat,
        .acting_models = &.{},
        .long_range_models = 0,
        .pools_for = &.{.{ .target = 3, .acting_models = &.{}, .casualty_rule = .engaged }},
        .casualty_rule = .engaged,
    });
    const window = exec.view().decisionTop().?.reaction_window;
    try std.testing.expectEqual(3, window.trigger.attack_declared.target);
    // Nothing waits behind it for Unit 2.
    const offered = state.resolving[state.resolving.len - 1].kind.reaction_offer;
    try std.testing.expectEqual(1, offered.triggers.len);
}

test "close combat uses no Reaction named by the command" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    }, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    const sent: Command.Attack = .{ .unit = 1, .target = 2, .weapon = 1, .uses = .smart_shells };
    try std.testing.expectEqual(.not_eligible_now, (try attack(&exec, sent)).?);
}
