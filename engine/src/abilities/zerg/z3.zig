//! Zerg abilities, batch Z3 (Creep), one declaration per `AbilityId`.

const std = @import("std");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const command = @import("../../command.zig");
const content = @import("../../content.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const GameView = @import("../../game_view.zig").GameView;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the cards print them.
const creep_removal_distance = 100;
const tumor_spread_distance = 600;
const domineering_distance = 600;
const psionic_link_distance = 600;

const psionic_link_models_min = 7;

// Wild Mutation's `ability_defined`: whether its PRECISION is still to be spent. A Batch that
// spends it records 0 there (`attack/first_weapon.zig`).
const unspent_slot = 1;

/// `costs.zig` removes the Model and takes the BM off.
pub const consume: Ability = .{ .kind = .passive };
pub const creep_removal: Ability = .{
    .kind = .passive,
    .triggers = &.{.move_ended},
    .eligible = removalEligible,
    .on = removalOn,
};
pub const creep_speed: Ability = .{ .kind = .passive, .answer = creepSpeedAnswer };
pub const creep_spread_written: Ability = .{
    .kind = .active,
    .check = spreadCheck,
    .resolve = spreadResolve,
    .open_aim = true,
};
pub const creep_spread = Ability.sizedBy(&.{.creep_tumor}, creep_spread_written);
pub const domineering_presence: Ability = .{
    .kind = .active,
    .check = domineeringCheck,
    .resolve = markResolve,
    .answer = domineeringAnswer,
};
pub const excrete_creep_written: Ability = .{
    .kind = .active,
    .check = spreadCheck,
    .resolve = spreadResolve,
    .open_aim = true,
};
pub const excrete_creep = Ability.sizedBy(&.{.creep_tumor}, excrete_creep_written);
pub const glial_reconstitution: Ability = .{
    .kind = .active,
    .check = glialCheck,
    .resolve = glialResolve,
};
/// `tokens.underCardRules` gives the tumors both.
pub const living_glob_of_tissue: Ability = .{ .kind = .passive };
pub const lurking: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .eligible = lurkingEligible,
    .on = lurkingOn,
    .answer = lurkingAnswer,
};
pub const psionic_link: Ability = .{ .kind = .passive, .answer = psionicLinkAnswer };
pub const reactive_tissue: Ability = .{ .kind = .passive, .answer = reactiveTissueAnswer };
/// `Reader.onCreep` reads who prints it.
pub const source_of_creep: Ability = .{ .kind = .passive };
pub const spawn_creep_tumor_written: Ability = .{
    .kind = .active,
    .check = spawnCheck,
    .resolve = spawnResolve,
    .open_aim = true,
};
pub const spawn_creep_tumor = Ability.sizedBy(&.{.creep_tumor}, spawn_creep_tumor_written);
pub const speed_on_creep: Ability = .{ .kind = .passive, .answer = speedOnCreepAnswer };
pub const wild_mutation: Ability = .{
    .kind = .active,
    .check = wildMutationCheck,
    .resolve = wildMutationResolve,
    .answer = wildMutationAnswer,
};

/// An Enemy Unit's Move, Deploy, Run, Charge or Disengage. A PLACE is none of them (FAQ).
fn removalEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const moved = occasion.trigger.move_ended;
    if (reader.owner(moved.unit) == occasion.player) return false;
    return switch (moved.action) {
        .move, .deploy, .run, .charge, .disengage => true,
        .hold, .ranged_attack, .close_ranks, .close_combat_attack => false,
        .sabotage, .gather, .ability => false,
    };
}

fn removalOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const unit = occasion.trigger.move_ended.unit;
    // Events replace the slice, so this one stays as it was while it is walked.
    for (ctx.exec.view().tokens) |token| {
        if (token.kind != .creep_tumor or token.owner != occasion.player) continue;
        if (!ctx.reader.tokenWithin(unit, token.id, creep_removal_distance)) continue;
        try ctx.removeToken(token.id);
    }
}

fn creepSpeedAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .speed) return;
    const unit = question.speed.unit orelse return;
    if (holder.owner.owner != .unit or holder.owner.owner.unit != unit) return;
    if (reader.onCreep(unit)) question.speed.addModifier(2);
}

fn speedOnCreepAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .speed) return;
    const unit = question.speed.unit orelse return;
    // R-147: not one that moves during another Unit's turn.
    if (othersTurn(reader.view, unit)) return;
    if (reader.onCreep(unit)) question.speed.addModifier(1);
}

fn othersTurn(view: *const GameView, unit: ids.UnitId) bool {
    for (view.decisions) |decision| {
        if (decision == .unit_turn and decision.unit_turn.unit != unit) return true;
    }
    return false;
}

fn reactiveTissueAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .target_keywords) return;
    if (reader.onCreep(question.target_keywords.defender)) question.target_keywords.addDodge(1);
}

/// "Set a Creep Tumor token in base-to-base contact with this Unit."
fn spawnCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.creep_tumor) orelse return .ability_not_implemented;
    return spawnRefusal(reader, use, radius);
}

fn spawnRefusal(reader: *const Reader, use: abilities.Use, radius: i32) ?Rejection {
    return spotRefusal(reader, use, radius, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .base_contact,
    });
}

fn spawnResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try setTumor(ctx, use, tokens.radius(.creep_tumor).?, use.acting_unit);
}

/// Creep Spread and Excrete Creep print the same text.
fn spreadCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.creep_tumor) orelse return .ability_not_implemented;
    return spreadRefusal(reader, use, radius);
}

/// Within 6" of a Friendly Entry Edge or Friendly Creep Tumor; no Line of Sight.
fn spreadRefusal(reader: *const Reader, use: abilities.Use, radius: i32) ?Rejection {
    const anchors = spreadAnchors(reader, use.player) catch @panic("z3: out of memory");
    // With no anchor `placeable` would allow anywhere.
    if (anchors.len == 0) return .target_out_of_range;
    return spotRefusal(reader, use, radius, .{
        .anchors = anchors,
        .proximity = .{ .within = tumor_spread_distance },
    });
}

fn spreadAnchors(reader: *const Reader, player: ids.PlayerId) ![]const tokens.Anchor {
    var anchors: std.ArrayList(tokens.Anchor) = .empty;
    const view = reader.view;
    for (view.tokens) |token| {
        if (token.kind != .creep_tumor or token.owner != player) continue;
        try anchors.append(reader.arena, .{ .token = token.id });
    }
    const deployment = view.deployment orelse return anchors.items;
    const colour = view.players[player].colour orelse return anchors.items;
    const card = content.deploymentCard(view.rules_version, deployment);
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        const stretch = geometry.measure.entryStretch(&view.map, edge);
        try anchors.append(reader.arena, .{ .edge = stretch });
    }
    return anchors.items;
}

fn spreadResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    // A card's token goes with no Unit.
    try setTumor(ctx, use, tokens.radius(.creep_tumor).?, null);
}

/// The one target is the point the tumor's centre goes to.
fn spotRefusal(
    reader: *const Reader,
    use: abilities.Use,
    radius: i32,
    rule: tokens.Rule,
) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    if (tokens.refusal(reader.view, 1)) |refused| return refused;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = radius };
    return tokens.placeable(reader, circle, rule);
}

fn setTumor(ctx: *Ctx, use: abilities.Use, radius: i32, maker: ?ids.UnitId) Exec.Error!void {
    try ctx.addToken(.{
        .id = tokens.nextId(ctx.exec.view()),
        .kind = .creep_tumor,
        .owner = use.player,
        .from_unit = maker,
        .circle = .{ .centre = use.targets[0].point, .radius = radius },
    });
}

/// "Another Friendly Unit Within 6" (Line of Sight is not required)."
fn domineeringCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (friend == use.acting_unit.? or reader.owner(friend) != use.player) {
        return .target_illegal;
    }
    return reader.targetRefusal(use.owner, friend, domineering_distance, .{
        .line_of_sight = false,
    });
}

/// An Effect on the selected Unit whose source answers for it.
fn markResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn domineeringAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .objective_supply) return;
    if (question.objective_supply.unit != holder.effect.unit) return;
    question.objective_supply.addOnce(.domineering_presence, 1);
}

fn glialCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

fn glialResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const unit = use.acting_unit.?;
    const inches: u8 = if (ctx.reader.onCreep(unit)) 2 else 1;
    try ctx.addEffect(unit, .{
        .source = .glial_reconstitution,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = inches } },
    });
}

fn wildMutationCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    return if (reader.onCreep(use.acting_unit.?)) null else .target_illegal;
}

/// One Effect for both, since a second of the same source would replace it (R-047).
fn wildMutationResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .wild_mutation,
        .kind = .{ .ability_defined = .{ 0, unspent_slot } },
    });
}

fn wildMutationAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or holder.effect.effect.kind != .ability_defined) return;
    const held = holder.effect;
    switch (question.*) {
        .speed => |*tally| if (tally.unit == held.unit) tally.addBuff(1),
        .weapon => |*weapon| {
            // A weapon asks its target's Effects too.
            if (weapon.attacker != held.unit) return;
            if (held.effect.kind.ability_defined[unspent_slot] == 0) return;
            weapon.addKeywordOnce(.{ .precision = 1 }, .{
                .source = .wild_mutation,
                .lasts = .end_of_round,
            });
        },
        else => {},
    }
}

fn psionicLinkAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or holder.owner.owner != .unit) return;
    if (question.* != .ability_cost) return;
    const asked = &question.ability_cost;
    const unit = holder.owner.owner.unit;
    // A free ability does not use up the once a Round.
    if (asked.unit != unit or asked.cost == 0) return;
    if (reader.findEffect(unit, .psionic_link) != null) return;
    if (friendlyModelsNear(reader, unit) < psionic_link_models_min) return;
    asked.reduction +|= 1;
    asked.spend(.{ .source = .psionic_link, .lasts = .end_of_round });
}

/// The Unit's own Models are among them.
fn friendlyModelsNear(reader: *const Reader, unit: ids.UnitId) u32 {
    var count: u32 = 0;
    for (reader.view.units) |friend| {
        if (friend.owner != reader.owner(unit)) continue;
        count += reader.modelsWithin(friend.id, unit, psionic_link_distance);
    }
    return count;
}

/// The marker is an Effect of this ability naming the first Unit to make a Ranged Attack on
/// this one this Round: every Batch of that attack counts as it.
fn lurkingEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.effect != null or occasion.owner != .unit) return false;
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner.unit != attack.target or reader.view.phase != .assault) return false;
    // R-146: only the first attacking Unit is recorded.
    return reader.findEffect(attack.target, .lurking) == null;
}

fn lurkingOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const attack = occasion.trigger.attack_resolved;
    try ctx.addEffect(attack.target, .{
        .source = .lurking,
        .kind = .{ .ability_defined = .{ attack.unit, 0 } },
    });
}

fn lurkingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or holder.owner.owner != .unit) return;
    const unit = holder.owner.owner.unit;
    switch (question.*) {
        .evade_granted => |*asked| {
            if (asked.defender != unit or asked.attack_kind != .ranged) return;
            if (lurks(reader, unit, asked.attacker)) asked.granted = true;
        },
        .evade_roll => |*roll| {
            if (roll.defender != unit or roll.attack_kind != .ranged) return;
            if (!lurks(reader, unit, roll.attacker) or !reader.onCreep(unit)) return;
            roll.tally.addModifier(1);
        },
        else => {},
    }
}

fn lurks(reader: *const Reader, unit: ids.UnitId, attacker: ?ids.UnitId) bool {
    if (!reader.hasStatus(unit, .stationary)) return false;
    const first = reader.findEffect(unit, .lurking) orelse return true;
    return first.kind.ability_defined[0] == (attacker orelse return false);
}

/// A game with a Queen of player 0 at (1000, 1000), for the tumor placement that no command can
/// reach while the token has no size.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    scratch: @import("../../query/Scratch.zig"),
    state: @import("../../state.zig").State,

    /// Any size.
    const radius = 50;

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        const base: @import("../../unit.zig").Model = .{
            .position = .{ .x = 1000, .y = 1000 },
            .base = .{ .circle = .{ .radius = 98 } },
            .damage = 0,
        };
        const models = try arena.dupe(@TypeOf(base), &.{base});
        fixture.state = try @import("../../game.zig").handBuiltGame(arena, .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{},
        }, .current, 1);
        const queen: @import("../../unit.zig").Unit = .{
            .id = 1,
            .owner = 0,
            .profile = .queen,
            .deployed = true,
            .models = models,
        };
        fixture.state.public.units = try arena.dupe(@TypeOf(queen), &.{queen});
    }

    fn reader(fixture: *Fixture) Reader {
        fixture.scratch = .{ .arena = fixture.arena.allocator() };
        return .{
            .view = &fixture.state.public,
            .arena = fixture.arena.allocator(),
            .scratch = &fixture.scratch,
        };
    }

    fn use(targets: []const command.Target, ability: data.AbilityId) abilities.Use {
        return .{
            .player = 0,
            .owner = .{ .unit = 1 },
            .ability = ability,
            .acting_unit = 1,
            .targets = targets,
        };
    }
};

test "Spawn Creep Tumor: the token goes in base-to-base contact with the Queen" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const touching: []const command.Target = &.{.{ .point = .{ .x = 1148, .y = 1000 } }};
    const apart: []const command.Target = &.{.{ .point = .{ .x = 1160, .y = 1000 } }};
    const near = Fixture.use(touching, .spawn_creep_tumor);
    try std.testing.expectEqual(null, spawnRefusal(&reader, near, Fixture.radius));
    const far = Fixture.use(apart, .spawn_creep_tumor);
    try std.testing.expect(spawnRefusal(&reader, far, Fixture.radius) != null);

    var exec = Exec.init(fixture.arena.allocator(), &fixture.state);
    var ctx: Ctx = .{
        .exec = &exec,
        .reader = fixture.reader(),
        .player = 0,
        .ability = .spawn_creep_tumor,
        .resolving_floor = 0,
    };
    try setTumor(&ctx, near, Fixture.radius, 1);
    const placed = fixture.state.public.tokens[0];
    try std.testing.expectEqual(.creep_tumor, placed.kind);
    try std.testing.expectEqual(1, placed.from_unit);
    try std.testing.expectEqual(1148, placed.circle.centre.x);
}

test "Creep Spread: within 6 inches of a Friendly Creep Tumor, not an enemy's" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const targets: []const command.Target = &.{.{ .point = .{ .x = 2700, .y = 1000 } }};
    const spread = Fixture.use(targets, .creep_spread);
    const out = Rejection.target_out_of_range;
    try std.testing.expectEqual(out, spreadRefusal(&reader, spread, Fixture.radius));
    var token: @import("../../token.zig").Token = .{
        .id = 0,
        .kind = .creep_tumor,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 2000, .y = 1000 }, .radius = Fixture.radius },
    };
    fixture.state.public.tokens = &.{token};
    fixture.scratch.forget();
    try std.testing.expectEqual(out, spreadRefusal(&reader, spread, Fixture.radius));
    token.owner = 0;
    fixture.state.public.tokens = &.{token};
    fixture.scratch.forget();
    try std.testing.expectEqual(null, spreadRefusal(&reader, spread, Fixture.radius));
}
