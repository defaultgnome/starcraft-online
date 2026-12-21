//! Removing Models for a Unit's Total Damage (rules 8.7.4 step 5 and 8.7.5). The defender is
//! asked only when the legal orders differ in which Models die. Models are named by their index
//! as the Decision was pushed, in removal order.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Decision = @import("../decision.zig").Decision;
const characteristics = @import("../rules/characteristics.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const reactions = @import("../reactions.zig");
const notify = @import("../abilities/notify.zig");
const stack = @import("../decision_stack.zig");
const supply = @import("../rules/supply.zig");
const tokens = @import("../abilities/tokens.zig");
const artefact_hunt = @import("../missions/artefact_hunt.zig");
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const reader_file = @import("../abilities/reader.zig");
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const StatusKind = @import("../effect.zig").StatusKind;
const Trigger = @import("../trigger.zig").Trigger;
const limits = geometry.limits;

/// Which Models may be removed. An Engaged Unit follows the priority of rules 8.7.5 whatever
/// this says: it holds for casualties from any source.
pub const Rule = union(enum) {
    /// Unengaged target: only Models Visible to one of these, which must not be empty. Name
    /// every Model of the attacking Unit, in range or not (FAQ: any Model Visible to any of
    /// them may die).
    visible_to: []const Event.ModelRef,
    /// Engaged target: the priority order of rules 8.7.5.
    engaged,
    /// HITS from abilities that need no Line of Sight.
    any,
};

pub const CasualtySpec = struct {
    unit: ids.UnitId,
    /// The new Damage and what the Unit already carried, after reductions.
    total_damage: u16,
    rule: Rule,
    /// CONCENTRATED FIRE.
    removable_max: ?u8,
    /// R-065 measures from its Models; with none, the default order goes by index alone.
    attacker: ?ids.UnitId,
    /// INSTANT: no Reaction answers what the removal destroys.
    instant: bool = false,
};

pub const CasualtyResolution = struct {
    spec: CasualtySpec,
};

pub fn start(exec: *Exec, spec: CasualtySpec) Exec.Error!void {
    const unit = exec.view().findUnit(spec.unit).?;
    if (!unit.onBattlefield()) return;
    // What the total holds beyond the carried Damage is new.
    const dealt = spec.total_damage -| unit.damage;
    if (dealt > 0) {
        try exec.emit(.{ .damage_dealt = .{ .unit = spec.unit, .amount = dealt } });
    }
    // Reductions count against the carried Damage too (8.7.4 step 5).
    if (spec.total_damage == 0) return setDamage(exec, spec.unit, 0);
    const reader = exec.reader();
    const plan = makePlan(&reader, spec);
    const order = try defaultOrder(exec.arena, &plan, 0);
    // R-078: the Damage ends SHIELDED as it is assigned, whoever dies of it.
    const shield = reader.profile(spec.unit).shield orelse 0;
    if (spec.total_damage > shield) try loseShield(exec, spec.unit);
    // R-066.
    if (!ordersDiffer(&plan, 0, maskOf(order))) return remove(exec, spec, &plan, order);
    var held = spec;
    if (spec.rule == .visible_to) {
        held.rule = .{ .visible_to = try exec.arena.dupe(Event.ModelRef, spec.rule.visible_to) };
    }
    // The view shows the Total Damage the defender is picking for.
    try setDamage(exec, spec.unit, spec.total_damage);
    try stack.ask(exec, .{ .casualties = .{
        .player = unit.owner,
        .unit = spec.unit,
        .removable_max = @min(plan.removed_max, @popCount(plan.eligible)),
        .default = order,
        .eligible = plan.eligible,
    } }, .{ .answer = .{ .casualties = .{ .spec = held } } });
}

pub fn handleRemove(
    exec: *Exec,
    player: ids.PlayerId,
    models: []const ids.ModelIndex,
) Exec.Error!?Rejection {
    const spec = stack.peek(exec, .casualties).spec;
    const reader = exec.reader();
    assert(reader.owner(spec.unit) == player);
    const plan = makePlan(&reader, spec);
    var removed: Mask = 0;
    for (models) |model| {
        if (model >= plan.model_count) return .casualty_illegal;
        if (plan.candidates(removed) & bit(model) == 0) return .casualty_illegal;
        removed |= bit(model);
    }
    if (plan.candidates(removed) != 0) return .casualty_illegal;
    _ = try stack.answer(exec, .casualties);
    // The command's slice is the caller's.
    try remove(exec, spec, &plan, models);
    return null;
}

/// Where the defender stands after some picks: the removal order so far, and what may follow
/// it. With nothing to follow, `order` is complete.
pub const CasualtyChoices = struct {
    order: []const ids.ModelIndex,
    next: []const ids.ModelIndex,
};

/// `picked` and, after it, every pick the rules leave the defender no say in: one Model alone
/// may go next, or the same Models die whatever is picked.
pub fn choicesAfter(
    reader: *const Reader,
    asked: Decision.Casualties,
    picked: []const ids.ModelIndex,
) error{ IllegalPick, OutOfMemory }!CasualtyChoices {
    var plan = makePlan(reader, .{
        .unit = asked.unit,
        // The view shows the Total Damage while the defender picks.
        .total_damage = reader.unit(asked.unit).damage,
        .rule = .any,
        .removable_max = asked.removable_max,
        .attacker = null,
    });
    // Line of Sight is the attacker's, so the Decision carries it.
    if (!plan.engaged) plan.eligible = asked.eligible;
    var order: std.ArrayList(ids.ModelIndex) = .empty;
    var removed: Mask = 0;
    for (picked) |model| {
        if (model >= plan.model_count) return error.IllegalPick;
        if (plan.candidates(removed) & bit(model) == 0) return error.IllegalPick;
        removed |= bit(model);
        try order.append(reader.arena, model);
    }
    while (plan.candidates(removed) != 0) {
        const open = plan.candidates(removed);
        const rest = try defaultOrder(reader.arena, &plan, removed);
        if (!ordersDiffer(&plan, removed, removed | maskOf(rest))) {
            try order.appendSlice(reader.arena, rest);
            removed |= maskOf(rest);
        } else if (@popCount(open) == 1) {
            removed |= open;
            try order.append(reader.arena, @intCast(@ctz(open)));
        } else break;
    }
    var next: std.ArrayList(ids.ModelIndex) = .empty;
    const open = plan.candidates(removed);
    for (0..plan.model_count) |index| {
        if (open & bit(index) != 0) try next.append(reader.arena, @intCast(index));
    }
    return .{ .order = order.items, .next = next.items };
}

/// Destroys Models of one Unit, whatever the cause: they leave, Supply drops, a Destroyed Unit
/// loses what was on it and, unless `instant`, Reactions hear of it. `order` indexes the Models
/// as they are now.
pub fn destroy(
    exec: *Exec,
    id: ids.UnitId,
    order: []const ids.ModelIndex,
    instant: bool,
) Exec.Error!void {
    if (order.len == 0) return;
    const reader = exec.reader();
    const supply_before = supply.currentSupply(&reader, id);
    const was_infested = reader.unit(id).statuses.infestation;
    // R-078: losing the first Model ends SHIELDED.
    if (maskOf(order) & bit(0) != 0) try loseShield(exec, id);
    const models = reader.unit(id).models;
    const stood = try exec.arena.alloc(geometry.Circle, models.len);
    for (models, stood) |model, *circle| circle.* = reader_file.circleOf(model);
    var gone: Mask = 0;
    const fallen = try exec.arena.alloc(Trigger.ModelDestroyed, order.len);
    for (order, fallen) |model, *dead| {
        // Earlier removals moved the later Models down.
        const below: u8 = @popCount(gone & (bit(model) - 1));
        const now = model - below;
        dead.* = .{
            .unit = id,
            .position = reader.unit(id).models[now].position,
            .together = @intCast(order.len),
        };
        try exec.emit(.{ .model_removed = .{ .unit = id, .model = now } });
        gone |= bit(model);
    }
    const supply_after = supply.currentSupply(&reader, id);
    const reduced: Event.SupplyReduced = .{
        .unit = id,
        .owner = reader.owner(id),
        .amount = supply_before -| supply_after,
    };
    if (reduced.amount > 0) try exec.emit(.{ .supply_reduced = reduced });
    const destroyed = reader.unit(id).destroyed;
    if (destroyed or supply_after < supply_before) {
        const last = fallen[fallen.len - 1].position;
        const at = if (destroyed) last else reader.unit(id).models[0].position;
        try artefact_hunt.drop(exec, id, at);
    }
    if (destroyed) try endAll(exec, id);
    if (instant) return;
    for (fallen) |dead| try reactions.offer(exec, .{ .model_destroyed = dead });
    if (destroyed) try reactions.offer(exec, .{ .unit_destroyed = .{ .unit = id } });
    // A Destroyed infested Unit of 0 Supply still tells Jump and Carrier.
    if (reduced.amount == 0 and !(destroyed and was_infested)) return;
    try notify.fire(exec, .{ .supply_reduced = .{
        .unit = reduced.unit,
        .owner = reduced.owner,
        .amount = reduced.amount,
        .was_infested = was_infested,
        .stood = stood,
    } });
}

/// A set of the Unit's Models.
const Mask = u32;
comptime {
    assert(@bitSizeOf(Mask) >= limits.unit_model_count_max);
}
/// Enemy Units, by their place in the view.
const EnemySet = std.StaticBitSet(limits.unit_count_max);
/// Soft limit: partial removals compared before the defender is simply asked.
const states_searched_max = 512;

/// What deciding casualties needs to know, taken before any Model is removed.
const Plan = struct {
    model_count: u8,
    damage: u16,
    removed_max: u8,
    engaged: bool = false,
    /// The Models the rule lets die; all of them for an Engaged Unit.
    eligible: Mask = 0,
    /// The Model carrying the Shield, which the default order takes last.
    shield_carrier: Mask = 0,
    /// In base-to-base contact with an enemy Model.
    in_contact: Mask = 0,
    hit_points: [limits.unit_model_count_max]u16 = undefined,
    engaged_with: [limits.unit_model_count_max]EnemySet = undefined,
    /// Squared distance to the nearest attacking Model.
    distance: [limits.unit_model_count_max]i64 = undefined,

    fn all(plan: *const Plan) Mask {
        return @intCast((@as(u64, 1) << @intCast(plan.model_count)) - 1);
    }

    /// The Models the rules allow to be removed next, whatever the Damage.
    fn allowed(plan: *const Plan, removed: Mask) Mask {
        const left = plan.all() & ~removed;
        if (!plan.engaged) return left & plan.eligible;
        const keepers = plan.soleEngagers(left);
        // A Model alone in keeping an Engagement dies only if no other Model of any tier can.
        const pool = if (left & ~keepers != 0) left & ~keepers else left;
        var tiers: [3]Mask = @splat(0);
        for (0..plan.model_count) |index| {
            const model = bit(index);
            if (pool & model == 0) continue;
            const outside = plan.engaged_with[index].count() == 0;
            const tier: usize = if (outside) 0 else if (plan.in_contact & model == 0) 1 else 2;
            tiers[tier] |= model;
        }
        for (tiers) |tier| {
            if (tier != 0) return tier;
        }
        return 0;
    }

    /// The Models that are each the only one Engaged with some enemy Unit.
    fn soleEngagers(plan: *const Plan, left: Mask) Mask {
        var once: EnemySet = .empty;
        var twice: EnemySet = .empty;
        for (0..plan.model_count) |index| {
            if (left & bit(index) == 0) continue;
            twice.setUnion(once.intersectWith(plan.engaged_with[index]));
            once.setUnion(plan.engaged_with[index]);
        }
        const alone = once.differenceWith(twice);
        var sole: Mask = 0;
        for (0..plan.model_count) |index| {
            if (left & bit(index) == 0) continue;
            if (plan.engaged_with[index].intersectWith(alone).count() > 0) sole |= bit(index);
        }
        return sole;
    }

    fn damageLeft(plan: *const Plan, removed: Mask) u16 {
        var left = plan.damage;
        for (0..plan.model_count) |index| {
            if (removed & bit(index) != 0) left -= plan.hit_points[index];
        }
        return left;
    }

    /// The Models that may be removed now; while there is one, one must be.
    fn candidates(plan: *const Plan, removed: Mask) Mask {
        if (@popCount(removed) >= plan.removed_max) return 0;
        const left = plan.damageLeft(removed);
        var affordable = plan.allowed(removed);
        for (0..plan.model_count) |index| {
            if (plan.hit_points[index] > left) affordable &= ~bit(index);
        }
        return affordable;
    }

    /// R-067: what stays on the Damage Marker once no more Models can be removed. CONCENTRATED
    /// FIRE at its limit discards it (FAQ).
    fn damageKept(plan: *const Plan, removed: Mask) u16 {
        if (@popCount(removed) >= plan.removed_max) return 0;
        if (plan.allowed(removed) == 0) return 0;
        return plan.damageLeft(removed);
    }

    /// R-065: the farthest from the attackers, then the highest index; the Shield last.
    fn preferred(plan: *const Plan, choices: Mask) ids.ModelIndex {
        const spared = choices & ~plan.shield_carrier;
        const pool = if (spared != 0) spared else choices;
        var best: ?usize = null;
        for (0..plan.model_count) |index| {
            if (pool & bit(index) == 0) continue;
            if (best == null or plan.distance[index] >= plan.distance[best.?]) best = index;
        }
        return @intCast(best.?);
    }
};

fn bit(index: usize) Mask {
    return @as(Mask, 1) << @intCast(index);
}

/// What follows `from` when every pick is the preferred one.
fn defaultOrder(
    arena: Allocator,
    plan: *const Plan,
    from: Mask,
) Allocator.Error![]const ids.ModelIndex {
    var order: std.ArrayList(ids.ModelIndex) = .empty;
    var removed = from;
    for (0..plan.model_count) |_| {
        const choices = plan.candidates(removed);
        if (choices == 0) break;
        const model = plan.preferred(choices);
        removed |= bit(model);
        try order.append(arena, model);
    }
    return order.items;
}

fn maskOf(models: []const ids.ModelIndex) Mask {
    var mask: Mask = 0;
    for (models) |model| mask |= bit(model);
    return mask;
}

/// Whether some legal order going on from `from` kills other Models than `outcome`.
fn ordersDiffer(plan: *const Plan, from: Mask, outcome: Mask) bool {
    var total: u32 = 0;
    for (0..plan.model_count) |index| {
        if (plan.eligible & bit(index) != 0) total += plan.hit_points[index];
    }
    // Enough to kill all that may die, in any order.
    if (total <= plan.damage and @popCount(plan.eligible) <= plan.removed_max) return false;
    var states: [states_searched_max]Mask = undefined;
    states[0] = from;
    var count: usize = 1;
    var next: usize = 0;
    while (next < count) : (next += 1) {
        const removed = states[next];
        const choices = plan.candidates(removed);
        if (choices == 0 and removed != outcome) return true;
        for (0..plan.model_count) |index| {
            if (choices & bit(index) == 0) continue;
            const after = removed | bit(index);
            if (std.mem.findScalar(Mask, states[0..count], after) != null) continue;
            if (count == states.len) return true;
            states[count] = after;
            count += 1;
        }
    }
    return false;
}

fn makePlan(reader: *const Reader, spec: CasualtySpec) Plan {
    if (spec.rule == .visible_to) assert(spec.rule.visible_to.len > 0);
    const unit = reader.unit(spec.unit);
    var plan: Plan = .{
        .model_count = @intCast(unit.models.len),
        .damage = spec.total_damage,
        .removed_max = spec.removable_max orelse limits.unit_model_count_max,
    };
    const hit_points = characteristics.hitPoints(reader, spec.unit);
    @memset(plan.hit_points[0..plan.model_count], hit_points);
    // FAQ: the first Model has the Shield's Hit Points too, SHIELDED or not.
    const shield = reader.profile(spec.unit).shield orelse 0;
    if (shield > 0 and !unit.first_model_removed) {
        plan.hit_points[0] += shield;
        plan.shield_carrier = bit(0);
    }
    const board = reader.loadBoard();
    for (board.bodies) |body| {
        if (body.unit == spec.unit) lookAround(reader.view, board, spec, body, &plan);
    }
    if (plan.engaged or spec.rule != .visible_to) plan.eligible = plan.all();
    return plan;
}

/// Fills in what one Model of the target is Engaged with, seen by and how far from.
fn lookAround(
    view: *const GameView,
    board: *const geometry.Board,
    spec: CasualtySpec,
    body: geometry.Body,
    plan: *Plan,
) void {
    const model = body.model;
    plan.engaged_with[model] = .empty;
    plan.distance[model] = std.math.maxInt(i64);
    for (board.bodies) |other| {
        if (geometry.engagement.modelsEngaged(board, body, other)) {
            for (view.units, 0..) |unit, index| {
                if (unit.id == other.unit) plan.engaged_with[model].set(index);
            }
            plan.engaged = true;
            if (geometry.inBaseContact(body.circle, other.circle)) {
                plan.in_contact |= bit(model);
            }
        }
        if (other.unit == spec.attacker) {
            const from = other.circle.centre;
            const apart = geometry.int_math.distanceSquared(body.circle.centre, from);
            plan.distance[model] = @min(plan.distance[model], apart);
        }
        if (spec.rule != .visible_to or !isNamed(spec.rule.visible_to, other)) continue;
        if (geometry.line_of_sight.visible(board, other.viewpoint(), body.viewpoint())) {
            plan.eligible |= bit(model);
        }
    }
}

fn isNamed(refs: []const Event.ModelRef, body: geometry.Body) bool {
    for (refs) |ref| {
        if (ref.unit == body.unit and ref.model == body.model) return true;
    }
    return false;
}

/// Emits what removing `order` does: the Damage Marker, then the Models.
fn remove(
    exec: *Exec,
    spec: CasualtySpec,
    plan: *const Plan,
    order: []const ids.ModelIndex,
) Exec.Error!void {
    try setDamage(exec, spec.unit, plan.damageKept(maskOf(order)));
    try destroy(exec, spec.unit, order, spec.instant);
}

fn loseShield(exec: *Exec, id: ids.UnitId) Exec.Error!void {
    if (!exec.view().findUnit(id).?.statuses.shielded) return;
    try exec.emit(.{ .status_changed = .{ .unit = id, .status = .shielded, .on = false } });
}

fn setDamage(exec: *Exec, id: ids.UnitId, damage: u16) Exec.Error!void {
    const carried = exec.view().findUnit(id).?.damage;
    if (damage > carried) {
        const amount = damage - carried;
        try exec.emit(.{ .damage_added = .{ .unit = id, .amount = amount, .non_lethal = false } });
    } else if (damage < carried) {
        try exec.emit(.{ .damage_removed = .{ .unit = id, .amount = carried - damage } });
    }
}

/// Rules 7.4: everything on a Destroyed Unit ends, and its tokens go unless STAY IN PLAY or kept
/// by their text. What it put on other Units stays.
fn endAll(exec: *Exec, id: ids.UnitId) Exec.Error!void {
    // Each event replaces the slice a loop walks; the one walked stays as it was.
    for (exec.view().findUnit(id).?.effects) |held| {
        try exec.emit(.{ .effect_removed = .{ .unit = id, .source = held.source } });
    }
    const statuses = exec.view().findUnit(id).?.statuses;
    for (std.enums.values(StatusKind)) |kind| {
        const on = switch (kind) {
            inline else => |status| @field(statuses, @tagName(status)),
        };
        if (!on) continue;
        try exec.emit(.{ .status_changed = .{ .unit = id, .status = kind, .on = false } });
    }
    for (exec.view().tokens) |token| {
        if (token.from_unit != id or !tokens.removedWithMaker(token)) continue;
        try tokens.remove(exec, token);
    }
}
