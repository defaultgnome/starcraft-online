//! Zerg abilities that make, spread, remove or use Creep, Creep cards included:
//! add a Creep ability here.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const command = @import("../../command.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Fixture = @import("../fixture.zig").Fixture;
const GameView = @import("../../game_view.zig").GameView;
const Model = @import("../../unit.zig").Model;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Unit = @import("../../unit.zig").Unit;
const shared = @import("shared.zig");
const impactModifierAnswer = shared.impactModifierAnswer;
const setTumor = shared.setTumor;
const spawnRefusal = shared.spawnRefusal;
const spreadRefusal = shared.spreadRefusal;

// Distances in 1/100 inch, as the cards print them.
const creep_removal_distance = 100;

/// Any size.
const test_radius = 50;

pub const creep_removal: Ability = .{
    .kind = .passive,
    .triggers = &.{.move_ended},
    .eligible = removalEligible,
    .on = removalOn,
};
/// `tokens.underCardRules` gives the tumors both.
pub const living_glob_of_tissue: Ability = .{ .kind = .passive };
pub const malevolent_matriarch: Ability = .{
    .kind = .passive,
    .triggers = &.{.charge_declared},
    .eligible = matriarchEligible,
    .on = matriarchOn,
    .answer = impactModifierAnswer,
};
pub const reactive_tissue: Ability = .{ .kind = .passive, .answer = reactiveTissueAnswer };
pub const speed_on_creep: Ability = .{ .kind = .passive, .answer = speedOnCreepAnswer };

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

fn removalOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const unit = occasion.trigger.move_ended.unit;
    // Events replace the slice, so this one stays as it was while it is walked.
    for (ctx.reader.view.tokens) |token| {
        if (token.kind != .creep_tumor or token.owner != occasion.player) continue;
        if (!ctx.reader.tokenWithin(unit, token.id, creep_removal_distance)) continue;
        try ctx.removeToken(token.id);
    }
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

/// A game with a Queen of player 0 at (1000, 1000), for the tumor placement that no command can
/// reach while the token has no size.
fn queenGame(fixture: *Fixture) !void {
    const base: Model = .{
        .position = .{ .x = 1000, .y = 1000 },
        .base = .{ .circle = .{ .radius = 98 } },
        .damage = 0,
    };
    try fixture.init(.{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    });
    const queen: Unit = .{
        .id = 1,
        .owner = 0,
        .profile = .queen,
        .deployed = true,
        .models = try fixture.arena.allocator().dupe(Model, &.{base}),
    };
    fixture.state.public.units = try fixture.arena.allocator().dupe(Unit, &.{queen});
}

fn useAt(targets: []const command.Target, ability: data.AbilityId) abilities.Use {
    return .{
        .player = 0,
        .owner = .{ .unit = 1 },
        .ability = ability,
        .acting_unit = 1,
        .targets = targets,
    };
}

/// "Declares a Charge while ON CREEP": read at the declaration, not where the Charge ends.
fn matriarchEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    // The Effect this leaves is its own ability's: only the card listens.
    if (occasion.effect != null) return false;
    const unit = occasion.trigger.charge_declared.unit;
    return reader.owner(unit) == occasion.player and reader.onCreep(unit);
}

fn matriarchOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try ctx.addEffect(occasion.trigger.charge_declared.unit, .{
        .source = .malevolent_matriarch,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

test "Spawn Creep Tumor: the token goes in base-to-base contact with the Queen" {
    var fixture: Fixture = undefined;
    try queenGame(&fixture);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const touching: []const command.Target = &.{.{ .point = .{ .x = 1148, .y = 1000 } }};
    const apart: []const command.Target = &.{.{ .point = .{ .x = 1160, .y = 1000 } }};
    const near = useAt(touching, .spawn_creep_tumor);
    try std.testing.expectEqual(null, spawnRefusal(&reader, near, test_radius));
    const far = useAt(apart, .spawn_creep_tumor);
    try std.testing.expect(spawnRefusal(&reader, far, test_radius) != null);

    var ctx = fixture.ctxOf(0, .spawn_creep_tumor);
    try setTumor(&ctx, near, test_radius, 1);
    const placed = fixture.state.public.tokens[0];
    try std.testing.expectEqual(.creep_tumor, placed.kind);
    try std.testing.expectEqual(1, placed.from_unit);
    try std.testing.expectEqual(1148, placed.circle.centre.x);
}

test "Creep Spread: within 6 inches of a Friendly Creep Tumor, not an enemy's" {
    var fixture: Fixture = undefined;
    try queenGame(&fixture);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const targets: []const command.Target = &.{.{ .point = .{ .x = 2700, .y = 1000 } }};
    const spread = useAt(targets, .creep_spread);
    const out = Rejection.target_out_of_range;
    try std.testing.expectEqual(out, spreadRefusal(&reader, spread, test_radius));
    var token: @import("../../token.zig").Token = .{
        .id = 0,
        .kind = .creep_tumor,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 2000, .y = 1000 }, .radius = test_radius },
    };
    fixture.state.public.tokens = &.{token};
    fixture.changed();
    try std.testing.expectEqual(out, spreadRefusal(&reader, spread, test_radius));
    token.owner = 0;
    fixture.state.public.tokens = &.{token};
    fixture.changed();
    try std.testing.expectEqual(null, spreadRefusal(&reader, spread, test_radius));
}

test "Creep Spread out of memory is kept in the Scratch, not a panic" {
    var fixture: Fixture = undefined;
    try queenGame(&fixture);
    defer fixture.arena.deinit();
    const token: @import("../../token.zig").Token = .{
        .id = 0,
        .kind = .creep_tumor,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 2000, .y = 1000 }, .radius = test_radius },
    };
    fixture.state.public.tokens = &.{token};
    fixture.changed();
    var reader = fixture.reader();
    reader.arena = .failing;
    const targets: []const command.Target = &.{.{ .point = .{ .x = 2700, .y = 1000 } }};
    const spread = useAt(targets, .creep_spread);
    _ = spreadRefusal(&reader, spread, test_radius);
    try std.testing.expectError(error.OutOfMemory, reader.scratch.?.check());
}
