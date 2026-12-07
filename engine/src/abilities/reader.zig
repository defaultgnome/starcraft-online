//! How ability code looks at a game. It wraps only a view, so the same checks run in the browser.
//! Every id passed in must name a Unit of the view, and the view must load as a board: whoever
//! takes a command or a query checks both first.

const std = @import("std");
const data = @import("data");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const rules_version = @import("../rules_version.zig");
const scene = @import("../query/scene.zig");
const supply = @import("../rules/supply.zig");
const unit_file = @import("../unit.zig");
const Event = @import("../event.zig").Event;
const GameView = @import("../game_view.zig").GameView;
const Unit = unit_file.Unit;

/// Part 11, HIDDEN: seen only from this close, in 1/100 inch.
const hidden_sight_distance = 400;

pub const Reader = struct {
    view: *const GameView,
    /// Scratch memory for geometry.
    arena: std.mem.Allocator,

    pub const FoundEffect = struct {
        unit: ids.UnitId,
        effect: effect.Effect,
    };

    pub fn before(reader: *const Reader, comptime version: rules_version.RulesVersion) bool {
        return rules_version.before(reader.view.rules_version, version);
    }

    /// The pointer and the slices behind it are the view as it is now: a `Ctx` method that
    /// changes the game replaces them, so ask again after one.
    pub fn unit(reader: *const Reader, id: ids.UnitId) *const Unit {
        return reader.view.findUnit(id).?;
    }

    pub fn profile(reader: *const Reader, id: ids.UnitId) *const data.UnitProfile {
        return content.unitProfile(reader.view.rules_version, reader.unit(id).profile);
    }

    pub fn owner(reader: *const Reader, id: ids.UnitId) ids.PlayerId {
        return reader.unit(id).owner;
    }

    pub fn isEnemy(reader: *const Reader, a: ids.UnitId, b: ids.UnitId) bool {
        return reader.owner(a) != reader.owner(b);
    }

    pub fn onBattlefield(reader: *const Reader, id: ids.UnitId) bool {
        return reader.unit(id).onBattlefield();
    }

    pub fn hasStatus(reader: *const Reader, id: ids.UnitId, status: effect.StatusKind) bool {
        const statuses = reader.unit(id).statuses;
        return switch (status) {
            inline else => |kind| @field(statuses, @tagName(kind)),
        };
    }

    pub fn hasTag(reader: *const Reader, id: ids.UnitId, tag: data.CombatTag) bool {
        return std.mem.findScalar(data.CombatTag, reader.profile(id).combat_tags, tag) != null;
    }

    pub fn isUnique(reader: *const Reader, id: ids.UnitId) bool {
        return reader.profile(id).unique;
    }

    pub fn engaged(reader: *const Reader, id: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (reader.view.units) |other| {
            if (geometry.engagement.unitsEngaged(board, id, other.id)) return true;
        }
        return false;
    }

    /// Any Model of one within `distance` (1/100 inch) of any Model of the other, so a Unit on
    /// the battlefield is within range of itself (FAQ).
    pub fn unitWithin(reader: *const Reader, a: ids.UnitId, b: ids.UnitId, distance: i32) bool {
        if (!reader.onBattlefield(a) or !reader.onBattlefield(b)) return false;
        for (reader.unit(a).models) |from| {
            for (reader.unit(b).models) |to| {
                if (geometry.circlesWithin(circleOf(from), circleOf(to), distance)) return true;
            }
        }
        return false;
    }

    /// Any Model of `from` sees any Model of `to`.
    pub fn unitVisible(reader: *const Reader, from: ids.UnitId, to: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (board.bodies) |body| {
            if (body.unit != from) continue;
            if (reader.sees(board, body, to)) return true;
        }
        return false;
    }

    pub fn modelVisible(reader: *const Reader, from: Event.ModelRef, to: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (board.bodies) |body| {
            if (body.unit != from.unit or body.model != from.model) continue;
            return reader.sees(board, body, to);
        }
        return false;
    }

    pub fn findEffect(
        reader: *const Reader,
        id: ids.UnitId,
        source: data.AbilityId,
    ) ?effect.Effect {
        for (reader.unit(id).effects) |held| {
            if (held.source == source) return held;
        }
        return null;
    }

    /// The effect of `source` that `from_unit` made, on whatever living Unit carries it.
    pub fn findEffectFrom(
        reader: *const Reader,
        from_unit: ids.UnitId,
        source: data.AbilityId,
    ) ?FoundEffect {
        for (reader.view.units) |carrier| {
            // Rules 7.4: a Destroyed Unit's effects have ended.
            if (carrier.destroyed) continue;
            const held = reader.findEffect(carrier.id, source) orelse continue;
            if (held.from_unit == from_unit) return .{ .unit = carrier.id, .effect = held };
        }
        return null;
    }

    pub fn currentSupply(reader: *const Reader, id: ids.UnitId) u8 {
        return supply.currentSupply(reader, id);
    }

    pub fn activatedThisPhase(reader: *const Reader, id: ids.UnitId) bool {
        return reader.unit(id).activated_in == reader.view.phase;
    }

    /// The view as a Board, built anew in the arena.
    pub fn loadBoard(reader: *const Reader) *const geometry.Board {
        return scene.load(reader.arena, reader.view) catch |failure| switch (failure) {
            error.OutOfMemory => @panic("reader: out of memory"),
            else => @panic("reader: the view does not load as a board"),
        };
    }

    /// Part 11, HIDDEN: near any Model of a HIDDEN Unit, the whole Unit may be seen.
    pub fn revealed(
        reader: *const Reader,
        board: *const geometry.Board,
        eye: geometry.Body,
        target: ids.UnitId,
    ) bool {
        return !reader.hasStatus(target, .hidden) or nearAny(board, eye, target);
    }

    fn sees(
        reader: *const Reader,
        board: *const geometry.Board,
        eye: geometry.Body,
        target: ids.UnitId,
    ) bool {
        if (!reader.revealed(board, eye, target)) return false;
        for (board.bodies) |body| {
            if (body.unit != target) continue;
            const there = body.viewpoint();
            if (geometry.line_of_sight.visible(board, eye.viewpoint(), there)) return true;
        }
        return false;
    }
};

fn nearAny(board: *const geometry.Board, eye: geometry.Body, target: ids.UnitId) bool {
    for (board.bodies) |body| {
        if (body.unit != target) continue;
        if (geometry.circlesWithin(eye.circle, body.circle, hidden_sight_distance)) return true;
    }
    return false;
}

pub fn circleOf(model: unit_file.Model) geometry.Circle {
    return .{ .centre = model.position, .radius = model.base.circle.radius };
}

test "a Reader over the fixture view answers who is whose and what they are" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fixture = @embedFile("game_view_fixture");
    const view = try std.json.parseFromSliceLeaky(GameView, arena.allocator(), fixture, .{});
    const reader: Reader = .{ .view = &view, .arena = arena.allocator() };
    const first = view.units[0];
    const second = view.units[1];
    try std.testing.expectEqual(first.owner, reader.owner(first.id));
    try std.testing.expect(reader.isEnemy(first.id, second.id));
    try std.testing.expect(!reader.isEnemy(first.id, first.id));
    try std.testing.expect(reader.hasTag(first.id, .ground));
    try std.testing.expect(!reader.hasTag(first.id, .flying));
}

test "statuses, effects, Supply and Activation Markers are read from the Unit" {
    const slow: effect.Effect = .{
        .source = .concussive_shells,
        .from_unit = 7,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 2 } },
    };
    const model: unit_file.Model = .{
        .position = .{ .x = 100, .y = 100 },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    };
    const models: [6]unit_file.Model = @splat(model);
    var units = [_]Unit{.{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = true,
        .models = &models,
        .statuses = .{ .burrowed = true },
        .effects = &.{slow},
        .activated_in = .movement,
    }};
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    const reader: Reader = .{ .view = &view, .arena = std.testing.allocator };
    try std.testing.expect(reader.hasStatus(1, .burrowed));
    try std.testing.expect(!reader.hasStatus(1, .hidden));
    try std.testing.expect(!reader.isUnique(1));
    try std.testing.expect(reader.findEffect(1, .concussive_shells) != null);
    try std.testing.expect(reader.findEffect(1, .stimpack) == null);
    try std.testing.expectEqual(1, reader.findEffectFrom(7, .concussive_shells).?.unit);
    try std.testing.expect(reader.findEffectFrom(8, .concussive_shells) == null);
    // Marines 9/6/3 Models: Supply 2/1/0.
    try std.testing.expectEqual(1, reader.currentSupply(1));
    try std.testing.expect(reader.activatedThisPhase(1));
    units[0].destroyed = true;
    try std.testing.expect(reader.findEffectFrom(7, .concussive_shells) == null);
}
