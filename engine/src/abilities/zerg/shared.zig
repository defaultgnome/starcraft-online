//! Helpers more than one Zerg ability file uses.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const content = @import("../../content.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const impact = @import("../impact.zig");
const reserves = @import("../reserves.zig");
const tokens = @import("../tokens.zig");
const Ctx = @import("../ctx.zig").Ctx;
const Effect = @import("../../effect.zig").Effect;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Token = @import("../../token.zig").Token;
const WeaponPhase = @import("../../effect.zig").WeaponPhase;

// Distances in 1/100 inch, as the cards print them.
pub const tumor_spread_distance = 600;

pub fn closeCombatCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .combat);
}

/// No targets, and a weapon of `phase` for the grant to change.
pub fn weaponCheck(reader: *const Reader, use: abilities.Use, phase: WeaponPhase) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const carried = reader.loadout(use.acting_unit.?);
    for (carried.slots()) |slot| {
        if (slot.weapon.phase == phase) return null;
    }
    return .target_illegal;
}

/// Until the End of the Round, on the active Unit, sourced by the ability used.
pub fn grant(ctx: *Ctx, use: abilities.Use, kind: Effect.Kind) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{ .source = use.ability, .kind = kind });
}

pub fn spawnRefusal(reader: *const Reader, use: abilities.Use, radius: i32) ?Rejection {
    return spotRefusal(reader, use, radius, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .base_contact,
    });
}

/// Within 6" of a Friendly Entry Edge or Friendly Creep Tumor; no Line of Sight.
pub fn spreadRefusal(reader: *const Reader, use: abilities.Use, radius: i32) ?Rejection {
    const anchors = spreadAnchors(reader, use.player) catch |err| switch (err) {
        // A check answers with a Rejection only, so the failure is kept in the Scratch, which
        // whoever owns it checks before trusting the answer (`Scratch`).
        error.OutOfMemory => {
            reader.scratch.?.failure = error.OutOfMemory;
            return .target_out_of_range;
        },
    };
    // With no anchor `placeable` would allow anywhere.
    if (anchors.len == 0) return .target_out_of_range;
    return spotRefusal(reader, use, radius, .{
        .anchors = anchors,
        .proximity = .{ .within = tumor_spread_distance },
    });
}

pub fn spreadAnchors(
    reader: *const Reader,
    player: ids.PlayerId,
) std.mem.Allocator.Error![]const tokens.Anchor {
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

/// The one target is the point the tumor's centre goes to.
pub fn spotRefusal(
    reader: *const Reader,
    use: abilities.Use,
    radius: i32,
    rule: tokens.Rule,
) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    if (aim.oneToken(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = radius };
    return tokens.placeable(reader, circle, rule);
}

pub fn setTumor(ctx: *Ctx, use: abilities.Use, radius: i32, maker: ?ids.UnitId) Ctx.Error!void {
    _ = try ctx.addToken(.{
        .kind = .creep_tumor,
        .owner = use.player,
        .from_unit = maker,
        .circle = .{ .centre = use.targets[0].point, .radius = radius },
    });
}

/// Only a Unit with IMPACT has Hit Rolls for the modifier to change.
pub fn impactCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (impact.printed(reader.profile(use.acting_unit.?)) == null) return .target_illegal;
    return null;
}

/// An Effect on the active Unit that the ability's `answer` reads.
pub fn markResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// The Unit carrying the Effect asked, or null where a card or Unit printing it is.
pub fn carrierOf(holder: abilities.Holder) ?ids.UnitId {
    return switch (holder) {
        .effect => |held| held.unit,
        .owner, .token => null,
    };
}

/// FAQ: each named source is its own modifier, so they stack.
pub fn impactModifierAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const carrier = carrierOf(holder) orelse return;
    if (question.* != .impact or question.impact.attacker != carrier) return;
    question.impact.hit.addModifier(1);
}

/// The one point the use names, as a token of `kind` there.
pub fn namedSpot(use: abilities.Use, index: usize, radius: i32) ?geometry.Circle {
    return switch (use.targets[index]) {
        .point => |point| .{ .centre = point, .radius = radius },
        else => null,
    };
}

/// Why one token of `kind` cannot be set at the point named, or null.
pub fn oneTokenRefusal(
    reader: *const Reader,
    use: abilities.Use,
    kind: Token.Kind,
    rule: tokens.Rule,
) ?Rejection {
    const radius = tokens.radius(kind) orelse return .ability_not_implemented;
    if (use.targets.len != 1) return .target_illegal;
    if (aim.oneToken(reader, use)) |why| return why;
    const circle = namedSpot(use, 0, radius) orelse return .target_illegal;
    return tokens.placeable(reader, circle, rule);
}

pub fn setToken(ctx: *Ctx, token: Token.New) Ctx.Error!void {
    _ = try ctx.addToken(token);
}

/// A token of `kind` at the point named by target `index`, made by the acting Unit if any.
pub fn tokenAt(use: abilities.Use, index: usize, kind: Token.Kind) Token.New {
    return .{
        .kind = kind,
        .owner = use.player,
        .from_unit = use.acting_unit,
        .circle = namedSpot(use, index, tokens.radius(kind).?).?,
    };
}

/// Whether the Unit has lost Models it could RESPAWN.
pub fn missingModels(reader: *const Reader, unit: ids.UnitId) bool {
    const held = reader.unit(unit);
    return held.models.len < held.model_count_starting;
}

/// Why a card cannot give this Unit the Burrowed Status: it wants an Unengaged Ground Unit.
pub fn burrowRefusal(reader: *const Reader, unit: ids.UnitId) ?Rejection {
    if (!reader.hasTag(unit, .ground) or reader.engaged(unit)) return .target_illegal;
    // R-111: a Biological Structure cannot gain BURROWED, and that is all the card does.
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    return null;
}
