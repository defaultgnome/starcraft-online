//! Zerg abilities, batch Z4, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.
//!
//! An ability that sets a token is refused while the data gives that token no size (D13), and is
//! not listed as usable until then.

const std = @import("std");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const questions = @import("../../rules/question.zig");
const command = @import("../../command.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const eligibility = @import("../../query/eligibility.zig");
const reserves = @import("../reserves.zig");
const targeting = @import("../../attack/targeting.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = questions.Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Token = @import("../../token.zig").Token;

// Distances in 1/100 inch.
const bile_range = 1400;
const bile_area = 100;
const bile_area_bloated = 200;
const bombard_range = 2400;
const bombard_spot_distance = 300;
const dark_swarm_set_range = 400;
const dark_swarm_reach = 400;
const deep_tunnel_range = 1200;
const leaping_strike_distance = 600;
const lunge_reach = 1000;
const oversight_reach = 600;

const bile_hits = 5;
const bile_hit_damage = 1;
const potent_bile_armour_debuff = 1;
const poison_damage = 2;
const larva_models = 2;
const reconstitution_models = 2;
const reconstitution_models_on_creep = 3;
const bombard_weapon = "Bile Bomb";

pub const bloated_bile_ducts: Ability = .{ .kind = .passive };
pub const bombard_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = bombardCheck,
    .resolve = bombardResolve,
    .triggers = &.{.attack_resolved},
    .on = bombardResolved,
    // The Bile Bomb token answers for the Unit that set it.
    .aura = true,
    .answer = bombardAnswer,
};
pub const bombard = Ability.sizedBy(&.{.bile_bomb}, bombard_written);
pub const corrosive_bile_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = corrosiveBileGate,
    .check = corrosiveBileCheck,
    .resolve = corrosiveBileResolve,
    // The tokens outlast their Ravager, so they are what listens.
    .triggers = &.{.phase_ending},
    .listens_from_token = true,
    .eligible = corrosiveBileDue,
    .on = corrosiveBileBursts,
};
pub const corrosive_bile = Ability.sizedBy(&.{.corrosive_bile}, corrosive_bile_written);
pub const dark_swarm: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = darkSwarmEligible,
    .resolve = darkSwarmResolve,
};
pub const deep_tunnel_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = deepTunnelCheck,
    .resolve = deepTunnelResolve,
    .triggers = &.{.round_ending},
    .eligible = deepTunnelDue,
    .on = deepTunnelAsk,
    .resume_input = deepTunnelEmerge,
};
pub const deep_tunnel = Ability.sizedBy(&.{.ravager_burrow}, deep_tunnel_written);
pub const gestate_dark_swarm_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = gestateCheck,
    .resolve = gestateResolve,
};
pub const gestate_dark_swarm = Ability.sizedBy(&.{.dark_swarm}, gestate_dark_swarm_written);
pub const leaping_strike: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .gate = unengagedGate,
    .check = leapingStrikeCheck,
    .resolve = leapingStrikeResolve,
};
pub const lunge: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_resolved},
    .eligible = lungeEligible,
    .resolve = lungeResolve,
};
pub const oversight_mode_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = oversightCheck,
    .resolve = oversightResolve,
    .aura = true,
    .answer = oversightAnswer,
};
pub const oversight_mode = Ability.sizedBy(&.{.faction_indicator}, oversight_mode_written);
// Blocked: no Template sizes in the data (D2).
pub const plague = Ability.todo(.active);
pub const poisonous_essence: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = poisonResolve,
    .triggers = &.{.phase_ending},
    .eligible = poisonDue,
    .on = poisonSpreads,
};
pub const potent_bile: Ability = .{ .kind = .passive };
pub const spawn_larva: Ability = .{
    .kind = .active,
    .check = spawnLarvaCheck,
    .resolve = spawnLarvaResolve,
};
pub const tunnel_network: Ability = .{
    .kind = .active,
    .check = tunnelNetworkCheck,
    .resolve = tunnelNetworkResolve,
};
pub const zergling_reconstitution: Ability = .{
    .kind = .active,
    .check = reconstitutionCheck,
    .resolve = reconstitutionResolve,
};

fn unengagedGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.engaged(use.acting_unit.?)) .unit_engaged else null;
}

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

// Tokens.

/// The one point the use names, as a token of `kind` there.
fn namedSpot(use: abilities.Use, index: usize, radius: i32) ?geometry.Circle {
    return switch (use.targets[index]) {
        .point => |point| .{ .centre = point, .radius = radius },
        else => null,
    };
}

fn oneTokenGate(reader: *const Reader, _: abilities.Use) ?Rejection {
    return tokens.refusal(reader.view, 1);
}

/// Why one token of `kind` cannot be set at the point named, or null.
fn oneTokenRefusal(
    reader: *const Reader,
    use: abilities.Use,
    kind: Token.Kind,
    rule: tokens.Rule,
) ?Rejection {
    const radius = tokens.radius(kind) orelse return .ability_not_implemented;
    if (use.targets.len != 1) return .target_illegal;
    if (tokens.refusal(reader.view, 1)) |why| return why;
    const circle = namedSpot(use, 0, radius) orelse return .target_illegal;
    return tokens.placeable(reader, circle, rule);
}

fn setToken(ctx: *Ctx, use: abilities.Use, token: Token) Exec.Error!void {
    var set = token;
    set.id = tokens.nextId(ctx.exec.view());
    set.owner = use.player;
    try ctx.addToken(set);
}

/// A token of `kind` at the point named by target `index`, made by the acting Unit if any.
fn tokenAt(use: abilities.Use, index: usize, kind: Token.Kind) Token {
    return .{
        .id = 0,
        .kind = kind,
        .owner = use.player,
        .from_unit = use.acting_unit,
        .circle = namedSpot(use, index, tokens.radius(kind).?).?,
    };
}

fn bombardCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .bile_bomb, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = bombard_range },
    });
}

fn bombardResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var token = tokenAt(use, 0, .bile_bomb);
    token.displacement = true;
    try setToken(ctx, use, token);
}

/// A Bile Bomb attack near the token may ignore Range, Line of Sight and HIDDEN. Declaring one
/// marks the Bile Launcher (R-143).
fn bombardAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const token = switch (holder) {
        .token => |token| token,
        .owner, .effect => return,
    };
    if (token.kind != .bile_bomb) return;
    switch (question.*) {
        .range_origin => |*origin| {
            if (token.from_unit != origin.attacker) return;
            if (!std.mem.eql(u8, origin.weapon_name, bombard_weapon)) return;
            origin.allowTokenSpotter(token.id, bombard_spot_distance);
            origin.line_of_sight_waived = true;
            origin.ignores_hidden = true;
        },
        .weapon => |*asked| {
            if (token.from_unit != asked.attacker) return;
            if (!std.mem.eql(u8, asked.name, bombard_weapon)) return;
            const target = asked.target orelse return;
            if (!reader.tokenWithin(target, token.id, bombard_spot_distance)) return;
            // Changes nothing: it only records that the Batch used the token.
            asked.changeOnce(
                .{ .change = .{ .characteristic = .range, .amount = 0 }, .buff = true },
                .{ .source = .bombard, .lasts = .end_of_activation },
            );
        },
        else => {},
    }
}

/// The attack that used the token is over: a Creep Tumor takes its place.
fn bombardResolved(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    if (occasion.effect != null) return;
    const attack = occasion.trigger.attack_resolved;
    const unit = occasion.owner.unit;
    if (attack.unit != unit or !std.mem.eql(u8, attack.weapon, bombard_weapon)) return;
    if (ctx.reader.findEffect(unit, .bombard) == null) return;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.exec.view().tokens) |token| {
        // Removing it leaves the Creep Tumor.
        if (token.kind == .bile_bomb and token.from_unit == unit) try ctx.removeToken(token.id);
    }
    try ctx.removeEffect(unit, .bombard);
}

/// One token for each Model.
fn corrosiveBileGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const models = reader.unit(use.acting_unit.?).models.len;
    return tokens.refusal(reader.view, @intCast(models));
}

/// One point for each Model, within range of that Model, in Model order.
fn corrosiveBileCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.corrosive_bile) orelse return .ability_not_implemented;
    const unit = use.acting_unit.?;
    const models = reader.unit(unit).models.len;
    if (use.targets.len != models) return .target_illegal;
    if (tokens.refusal(reader.view, @intCast(models))) |why| return why;
    for (0..models) |index| {
        const circle = namedSpot(use, index, radius) orelse return .target_illegal;
        const model: tokens.Anchor = .{ .model = .{ .unit = unit, .model = @intCast(index) } };
        const rule: tokens.Rule = .{
            .anchors = &.{model},
            .proximity = .{ .within = bile_range },
        };
        if (tokens.placeable(reader, circle, rule)) |why| return why;
    }
    return null;
}

fn corrosiveBileResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    for (0..use.targets.len) |index| {
        var token = tokenAt(use, index, .corrosive_bile);
        token.survives_destruction = true;
        try setToken(ctx, use, token);
    }
}

fn corrosiveBileDue(_: *const Reader, occasion: abilities.Occasion) bool {
    return occasion.token != null and occasion.trigger.phase_ending.phase == .assault;
}

/// HITS for each of this Unit's tokens each Unit is within reach of, friend or foe; then the
/// tokens go.
fn corrosiveBileBursts(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const from = occasion.owner.unit;
    const maker = ctx.reader.unit(from);
    const bloated = std.mem.findScalar(data.UpgradeId, maker.upgrades, .bloated_bile_ducts);
    const potent = std.mem.findScalar(data.UpgradeId, maker.upgrades, .potent_bile) != null;
    const area: i32 = if (bloated != null) bile_area_bloated else bile_area;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.exec.view().tokens) |token| {
        if (token.kind != .corrosive_bile or token.from_unit != from) continue;
        for (ctx.exec.view().units) |unit| {
            if (!ctx.reader.tokenWithin(unit.id, token.id, area)) continue;
            const debuffed = potent and unit.owner != occasion.player;
            try ctx.hits(.{
                .unit = unit.id,
                .count = bile_hits,
                .damage = bile_hit_damage,
                .armour_debuff = if (debuffed) potent_bile_armour_debuff else 0,
            });
        }
        try ctx.removeToken(token.id);
    }
}

fn gestateCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .dark_swarm, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = dark_swarm_set_range },
        .seen_by = use.acting_unit.?,
    });
}

fn gestateResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var token = tokenAt(use, 0, .dark_swarm);
    token.displacement = true;
    try setToken(ctx, use, token);
}

/// A friendly target and this Defiler both near the same friendly Dark Swarm token.
fn darkSwarmEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const defiler = switch (occasion.owner) {
        .unit => |unit| unit,
        .card => return false,
    };
    const target = occasion.trigger.attack_declared.target;
    if (reader.owner(target) != occasion.player) return false;
    for (reader.view.tokens) |token| {
        if (token.kind != .dark_swarm or token.owner != occasion.player) continue;
        if (!reader.tokenWithin(target, token.id, dark_swarm_reach)) continue;
        if (reader.tokenWithin(defiler, token.id, dark_swarm_reach)) return true;
    }
    return false;
}

fn darkSwarmResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const target = use.trigger.?.attack_declared.target;
    const small = characteristics.size(&ctx.reader, target) == 1;
    try ctx.attackModifiers(.{ .evade_granted = true, .evade_modifier = @intFromBool(small) });
}

fn deepTunnelCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .ravager_burrow, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = deep_tunnel_range },
    });
}

fn deepTunnelResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var token = tokenAt(use, 0, .ravager_burrow);
    token.displacement = true;
    try setToken(ctx, use, token);
}

fn burrowOf(reader: *const Reader, unit: ids.UnitId) ?u16 {
    for (reader.view.tokens) |token| {
        if (token.kind == .ravager_burrow and token.from_unit == unit) return token.id;
    }
    return null;
}

fn deepTunnelDue(reader: *const Reader, occasion: abilities.Occasion) bool {
    return switch (occasion.owner) {
        .unit => |unit| burrowOf(reader, unit) != null,
        .card => false,
    };
}

fn deepTunnelAsk(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic });
}

fn deepTunnelEmerge(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Exec.Error!void {
    // Nothing reads targets, or a path beside declining.
    if (answer.targets.len != 0) {
        ctx.rejected = .target_illegal;
        return;
    }
    if (answer.decline) {
        if (answer.path != null) ctx.rejected = .end_illegal;
        return;
    }
    const unit = waiting.owner.unit;
    const token = burrowOf(&ctx.reader, unit) orelse return;
    // R-145. A refusal is left in `ctx.rejected` for the command.
    _ = try ctx.setAtTokenAs(unit, token, answer.path);
}

fn oversightCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .faction_indicator, .{});
}

fn oversightResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var token = tokenAt(use, 0, .faction_indicator);
    // The card's token: no Unit takes it with it.
    token.from_unit = null;
    try setToken(ctx, use, token);
}

fn oversightAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .detection) return;
    const unit = question.detection.unit;
    if (reader.owner(unit) == holder.token.owner) return;
    if (reader.tokenWithin(unit, holder.token.id, oversight_reach)) {
        question.detection.detected = true;
    }
}

// Moves.

fn leapingStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    if (use.path == null) return .end_illegal;
    return unengagedGate(reader, use);
}

fn leapingStrikeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    // A refusal is left in `ctx.rejected` for the command.
    _ = try ctx.place(use.acting_unit.?, use.path.?, leaping_strike_distance, .{});
}

fn isRangedWeapon(reader: *const Reader, attacker: ids.UnitId, name: []const u8) bool {
    const carried = reader.loadout(attacker);
    const slot = carried.slotNamed(name) orelse return false;
    return carried.weapons[slot].weapon.phase == .assault;
}

/// R-142: measured once the attack has resolved.
fn lungeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const hydralisk = switch (occasion.owner) {
        .unit => |unit| unit,
        .card => return false,
    };
    const attack = occasion.trigger.attack_resolved;
    if (attack.target == hydralisk or reader.owner(attack.target) != occasion.player) return false;
    if (!reader.onBattlefield(attack.unit)) return false;
    if (!reader.unitWithin(hydralisk, attack.target, lunge_reach)) return false;
    if (!isRangedWeapon(reader, attack.unit, attack.weapon)) return false;
    return !reader.engaged(hydralisk);
}

/// R-123: a Move of its full Speed Directly Towards the attacker.
fn lungeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const unit = use.owner.unit;
    const speed = characteristics.speed(&ctx.reader, unit) orelse return;
    try ctx.moveDirectly(.{
        .unit = unit,
        .target = .{ .unit = use.trigger.?.attack_resolved.unit },
        .direction = .towards,
        .distance = @as(i32, speed) * geometry.limits.units_per_inch,
    });
}

fn tunnelNetworkCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    // R-111
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    if (eligibility.actionTaken(reader.view, unit)) return .not_eligible_now;
    return if (reader.engaged(unit)) .unit_engaged else null;
}

fn tunnelNetworkResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}

// Poison and RESPAWN.

fn poisonResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .poisonous_essence,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// Only the marked Unit's Effect acts, not the card that prints the ability.
fn poisonDue(_: *const Reader, occasion: abilities.Occasion) bool {
    return occasion.effect != null and occasion.trigger.phase_ending.phase == .assault;
}

fn poisonSpreads(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const marked = occasion.carrier.?;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.exec.view().units) |unit| {
        if (unit.owner == occasion.player or !unit.onBattlefield()) continue;
        if (!ctx.reader.hasTag(unit.id, .biological)) continue;
        const board = ctx.reader.loadBoard();
        if (!geometry.engagement.unitsEngaged(board, marked, unit.id)) continue;
        try ctx.nonLethalDamageFrom(marked, unit.id, poison_damage);
    }
}

/// Whether the Unit has lost Models it could RESPAWN.
fn missingModels(reader: *const Reader, unit: ids.UnitId) bool {
    const held = reader.unit(unit);
    return held.models.len < held.model_count_starting;
}

fn spawnLarvaCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    const unit = use.acting_unit.?;
    if (reader.isUnique(unit) or !reader.hasTag(unit, .biological)) return .target_illegal;
    if (characteristics.size(reader, unit) != 1) return .target_illegal;
    return if (missingModels(reader, unit)) null else .not_eligible_now;
}

fn spawnLarvaResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.respawn(use.acting_unit.?, larva_models);
}

fn reconstitutionCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    return if (missingModels(reader, use.acting_unit.?)) null else .not_eligible_now;
}

fn reconstitutionResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const unit = use.acting_unit.?;
    const count: u8 = if (ctx.reader.onCreep(unit))
        reconstitution_models_on_creep
    else
        reconstitution_models;
    try ctx.respawn(unit, count);
}
