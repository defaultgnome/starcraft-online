//! IMPACT (X) Y (Part 11), and a Charge an ability declares. Immediately after a successful
//! Charge each Model in the Fighting or Supporting Rank makes X Impact Dice; one that is in the
//! ranks of a single target gives them all to it, one in the ranks of several splits them as the
//! charger says (`ChargeMove.impact`), else as R-102 does.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const charge = @import("../actions/charge.zig");
const close_combat = @import("../actions/close_combat.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const Ctx = @import("ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

const log = std.log.scoped(.impact);

/// Soft limit: Units one Charge may declare, by the command or an ability; `declare_charge` and
/// `Ctx.declareCharge` refuse more with `.target_illegal`. A split names one entry per declared
/// target, so this is also the width of `TargetMask`.
pub const targets_max = 8;
/// One bit per declared target, by its index.
const TargetMask = u8;

comptime {
    assert(@bitSizeOf(TargetMask) == targets_max);
}

/// A Charge that is not the Unit's Action (Lightning Dash).
pub const Charge = struct {
    unit: ids.UnitId,
    targets: []const ids.UnitId,
    /// May be declared while Engaged.
    ignore_engaged: bool = false,
    /// Whether it deals IMPACT Hits.
    impact: bool = true,
};

/// IMPACT (X) Y as the Unit's card prints it in Devastating Charge (D16).
pub const Printed = struct {
    dice_per_model: u8,
    target_number: u8,
};

/// A successful Charge: who charged whom.
pub const Charged = struct {
    unit: ids.UnitId,
    /// Every declared target, in order, those destroyed since included: a split names one entry
    /// for each. A target no longer on the battlefield receives no dice, so its entry must be 0.
    targets: []const ids.UnitId,
};

/// What the Charge leaves the charger's Impact Dice to go to.
const Plan = struct {
    dice_per_model: u8,
    /// One per Model in the ranks of a target that can receive dice: those targets.
    reach: []const TargetMask,
    /// Impact Dice hit on these, by target.
    target_numbers: []const u8,
    /// The Models that make each target's dice.
    makers: []const []const Event.ModelRef,

    fn total(plan: *const Plan) u32 {
        return @as(u32, plan.dice_per_model) * @as(u32, @intCast(plan.reach.len));
    }
};

pub fn declareCharge(ctx: *Ctx, declared: Charge) Exec.Error!?Rejection {
    const refused = try charge.declareFrom(ctx.exec, .{
        .unit = declared.unit,
        .targets = declared.targets,
        .ignore_engaged = declared.ignore_engaged,
        .impact = declared.impact,
    });
    if (refused) |why| ctx.rejected = why;
    return refused;
}

/// The Devastating Charge `profile` prints, if it prints one.
pub fn printed(profile: *const data.UnitProfile) ?Printed {
    for (profile.abilities) |text| {
        if (text.id == .devastating_charge) return parse(text.text).?;
    }
    return null;
}

/// "IMPACT (X) Y+" in an ability's text.
pub fn parse(text: []const u8) ?Printed {
    const opening = "IMPACT (";
    const at = std.mem.find(u8, text, opening) orelse return null;
    var rest: []const u8 = text[at + opening.len ..];
    const close = std.mem.findScalar(u8, rest, ')') orelse return null;
    const dice = std.fmt.parseInt(u8, rest[0..close], 10) catch return null;
    rest = rest[close + 1 ..];
    if (rest.len < 3 or rest[0] != ' ' or rest[2] != '+') return null;
    if (rest[1] < '2' or rest[1] > '6') return null;
    return .{ .dice_per_model = dice, .target_number = rest[1] - '0' };
}

/// Why the charger's split of its Impact Dice cannot be, or null. Empty is R-102's default.
pub fn allocationRefusal(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    charged: Charged,
    allocation: []const u16,
) Exec.Error!?Rejection {
    if (allocation.len == 0) return null;
    if (allocation.len != charged.targets.len) return .target_illegal;
    const plan = try planOf(lookup, exec, charged);
    return if (fits(&plan, allocation)) null else .target_illegal;
}

/// Starts an IMPACT attack for each target given dice, the first target's on top. A split
/// that no longer fits the board (a Reaction since removed a Model or destroyed a target it
/// gave dice to) gives way to R-102's.
pub fn start(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    charged: Charged,
    allocation: []const u16,
) Exec.Error!void {
    const plan = try planOf(lookup, exec, charged);
    const dice = if (allocation.len > 0 and fits(&plan, allocation))
        allocation
    else
        try defaultSplit(exec, &plan, charged.targets.len);
    var index = charged.targets.len;
    while (index > 0) {
        index -= 1;
        if (dice[index] == 0) continue;
        // Soft limit: the roll's dice count in a `u8`.
        if (dice[index] > sequence.hit_dice_count_max) {
            log.warn("{d} Impact Dice for Unit {d}, only {d} rolled", .{
                dice[index],
                charged.targets[index],
                sequence.hit_dice_count_max,
            });
        }
        try sequence.start(exec, .{
            .attacker = charged.unit,
            .weapon = "",
            .target = charged.targets[index],
            .phase = .combat,
            .acting_models = plan.makers[index],
            .long_range_models = 0,
            .impact = .{
                .dice = @intCast(@min(dice[index], sequence.hit_dice_count_max)),
                .target_number = plan.target_numbers[index],
            },
            .casualty_rule = .engaged,
        });
    }
}

/// The Impact Dice and who may receive them, from the board as it is now.
fn planOf(comptime lookup: abilities.Lookup, exec: *Exec, charged: Charged) Exec.Error!Plan {
    assert(charged.targets.len > 0);
    assert(charged.targets.len <= targets_max);
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const target_numbers = try exec.arena.alloc(u8, charged.targets.len);
    var receiving: TargetMask = 0;
    var dice_per_model: u8 = 0;
    const card = printed(reader.profile(charged.unit));
    for (charged.targets, target_numbers, 0..) |target, *number, index| {
        const asked = askImpact(lookup, &reader, charged.unit, target, card);
        if (index == 0) dice_per_model = asked.dice_per_model;
        number.* = asked.target_number;
        if (asked.receives) receiving |= bit(index);
    }
    if (card == null) dice_per_model = 0;
    const board = reader.loadBoard();
    var reach: std.ArrayList(TargetMask) = .empty;
    const makers = try exec.arena.alloc(std.ArrayList(Event.ModelRef), charged.targets.len);
    @memset(makers, .empty);
    for (board.bodies) |body| {
        if (body.unit != charged.unit) continue;
        var mask: TargetMask = 0;
        for (charged.targets, 0..) |target, index| {
            if (receiving & bit(index) == 0) continue;
            if (!close_combat.inRanks(board, body, target)) continue;
            mask |= bit(index);
            const ref: Event.ModelRef = .{ .unit = charged.unit, .model = body.model };
            try makers[index].append(exec.arena, ref);
        }
        if (mask != 0) try reach.append(exec.arena, mask);
    }
    const lists = try exec.arena.alloc([]const Event.ModelRef, charged.targets.len);
    for (lists, makers) |*list, made| list.* = made.items;
    return .{
        .dice_per_model = dice_per_model,
        .reach = reach.items,
        .target_numbers = target_numbers,
        .makers = lists,
    };
}

const Asked = struct {
    dice_per_model: u8,
    target_number: u8,
    receives: bool,
};

/// `Question.impact` to the charger for its dice and Hit Roll, to the target for immunity.
fn askImpact(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    unit: ids.UnitId,
    target: ids.UnitId,
    card: ?Printed,
) Asked {
    const base = card orelse Printed{ .dice_per_model = 0, .target_number = 6 };
    var question: characteristics.Question = .{ .impact = .{
        .attacker = unit,
        .target = target,
        .dice_per_model = base.dice_per_model,
    } };
    characteristics.askWith(lookup, reader, unit, &question);
    var immunity: characteristics.Question = .{ .impact = .{ .attacker = unit, .target = target } };
    var receives = reader.onBattlefield(target);
    if (receives) {
        characteristics.askWith(lookup, reader, target, &immunity);
        // Part 11: a HIDDEN Unit is immune to IMPACT.
        receives = !immunity.impact.immune and !reader.hasStatus(target, .hidden);
    }
    return .{
        .dice_per_model = question.impact.dice_per_model,
        .target_number = question.impact.hit.targetNumber(base.target_number),
        .receives = receives,
    };
}

/// Whether the split gives every die once, each to a target its Model is in the ranks of: the
/// totals match, and no set of targets asks more than the Models reaching any of them make.
fn fits(plan: *const Plan, allocation: []const u16) bool {
    assert(allocation.len == plan.target_numbers.len);
    var asked: u32 = 0;
    for (allocation) |dice| asked += dice;
    if (asked != plan.total()) return false;
    const set_count = @as(u32, 1) << @intCast(allocation.len);
    for (1..set_count) |set| {
        var demand: u32 = 0;
        for (allocation, 0..) |dice, index| {
            if (set & bit(index) != 0) demand += dice;
        }
        var makers: u32 = 0;
        for (plan.reach) |mask| {
            if (mask & set != 0) makers += 1;
        }
        if (demand > makers * plan.dice_per_model) return false;
    }
    return true;
}

/// R-102: each Model's dice to the first declared target it may give them to.
fn defaultSplit(exec: *Exec, plan: *const Plan, target_count: usize) Exec.Error![]const u16 {
    const dice = try exec.arena.alloc(u16, target_count);
    @memset(dice, 0);
    for (plan.reach) |mask| {
        assert(mask != 0);
        dice[@ctz(mask)] += plan.dice_per_model;
    }
    return dice;
}

fn bit(index: usize) TargetMask {
    assert(index < targets_max);
    return @as(TargetMask, 1) << @intCast(index);
}

comptime {
    @setEvalBranchQuota(100_000);
    for (content.tables(.current).units) |profile| {
        for (profile.abilities) |text| {
            if (text.id != .devastating_charge) continue;
            if (parse(text.text) == null) {
                @compileError("no IMPACT (X) Y+ in Devastating Charge of " ++ profile.name);
            }
        }
    }
}

test "IMPACT (X) Y+ is read from the ability's text" {
    const text = "Immediately after this Unit completes a successful Charge, resolve the " ++
        "IMPACT (6) 4+ effect.";
    try std.testing.expectEqual(Printed{ .dice_per_model = 6, .target_number = 4 }, parse(text));
    try std.testing.expectEqual(null, parse("IMPACT (x) 4+"));
    try std.testing.expectEqual(null, parse("IMPACT (2) 7+"));
    try std.testing.expectEqual(null, parse("no keyword here"));
}

test {
    _ = @import("impact_test.zig");
}
