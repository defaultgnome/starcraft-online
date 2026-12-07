//! A `GameView` as the geometry's `Board`. The view may come from JavaScript, so everything the
//! geometry only asserts is checked here and refused.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const GameView = @import("../game_view.zig").GameView;
const Unit = @import("../unit.zig").Unit;
const limits = geometry.limits;

pub const Error = Allocator.Error || error{
    InvalidMap,
    TooManyUnits,
    DuplicateUnit,
    TooManyModels,
    InvalidBase,
    OutsideBattlefield,
    UnknownUnit,
    UnitNotOnBattlefield,
};

/// Every Model of the deployed Units, with all terrain present. The view must outlive the result.
pub fn load(arena: Allocator, view: *const GameView) Error!*const geometry.Board {
    view.map.validate() catch return error.InvalidMap;
    // Also bounds the search for repeated ids.
    if (view.units.len > limits.board_model_count_max) return error.TooManyUnits;
    var bodies: std.ArrayList(geometry.Body) = .empty;
    for (view.units, 0..) |unit, index| {
        for (view.units[0..index]) |other| {
            if (other.id == unit.id) return error.DuplicateUnit;
        }
        if (unit.deployed) try appendBodies(arena, &bodies, view, unit);
    }
    const board = try arena.create(geometry.Board);
    board.* = .init(&view.map, geometry.allPresent(view.map.terrain.len), bodies.items);
    return board;
}

/// The Unit `id`, which has Models on the battlefield.
pub fn deployedUnit(view: *const GameView, id: ids.UnitId) Error!*const Unit {
    const unit = view.findUnit(id) orelse return error.UnknownUnit;
    if (!unit.deployed or unit.models.len == 0) return error.UnitNotOnBattlefield;
    return unit;
}

pub fn onBattlefield(map: *const Battlefield, point: geometry.Point) bool {
    if (point.x < 0 or point.x > map.width) return false;
    return point.y >= 0 and point.y <= map.height;
}

pub fn profileOf(version: RulesVersion, unit: *const Unit) *const data.UnitProfile {
    return content.unitProfile(version, unit.profile);
}

pub fn isFlying(profile: *const data.UnitProfile) bool {
    const tags = profile.combat_tags;
    return std.mem.findScalar(@TypeOf(tags[0]), tags, .flying) != null;
}

/// A Model of a deployed Unit, as the geometry sees it.
pub fn bodyOf(version: RulesVersion, unit: *const Unit, model: ids.ModelIndex) geometry.Body {
    const profile = profileOf(version, unit);
    return .{
        .unit = unit.id,
        .owner = unit.owner,
        .model = model,
        .circle = .{
            .centre = unit.models[model].position,
            .radius = unit.models[model].base.circle.radius,
        },
        // Only a Flying card has no Size.
        .size = profile.size orelse 0,
        .flying = isFlying(profile),
    };
}

fn appendBodies(
    arena: Allocator,
    bodies: *std.ArrayList(geometry.Body),
    view: *const GameView,
    unit: Unit,
) Error!void {
    if (unit.models.len > limits.unit_model_count_max) return error.TooManyModels;
    if (bodies.items.len + unit.models.len > limits.board_model_count_max) {
        return error.TooManyModels;
    }
    for (unit.models, 0..) |model, index| {
        const radius = model.base.circle.radius;
        if (radius < 1 or radius > limits.base_radius_max) return error.InvalidBase;
        // A Unit's Models share one card, and so one Base.
        if (radius != unit.models[0].base.circle.radius) return error.InvalidBase;
        if (!onBattlefield(&view.map, model.position)) return error.OutsideBattlefield;
        try bodies.append(arena, bodyOf(view.rules_version, &unit, @intCast(index)));
    }
}
