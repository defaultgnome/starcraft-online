//! What a Blast Template would cover: the browser's preview of an aim.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const limits = geometry.limits;
const ids = @import("../ids.zig");
const Event = @import("../event.zig").Event;
const Command = @import("../command.zig").Command;
const targeting = @import("../attack/targeting.zig");
const template = @import("../attack/template.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");

pub const Error = scene.Error;

/// The Models of one Unit under the template.
pub const CoveredUnit = struct {
    unit: ids.UnitId,
    models: []const ids.ModelIndex,
    /// A Unit besides the weapon's target: it takes Spillover.
    spillover: bool,
};

pub const BlastCover = struct {
    centre: geometry.Point,
    radius: i32,
    /// Empty when the aim is refused (no Model of the target in sight and Range).
    units: []const CoveredUnit,
};

/// With `attack`: the template of that weapon, centred on its target Model or slid on its base
/// (R-178); without: an ability's template at `centre`, which covers every Model under it.
pub fn blastCover(
    arena: Allocator,
    view: *const GameView,
    centre: ?geometry.Point,
    attack: ?Command.Attack,
) Error!BlastCover {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const shot = attack orelse return coverOf(arena, try template.cover(
        &reader,
        centre orelse return error.OutsideBattlefield,
        .ability,
    ), centre.?, null);
    _ = try scene.deployedUnit(view, shot.unit);
    const target = try scene.deployedUnit(view, shot.target);
    const none: BlastCover = .{
        .centre = target.models[0].position,
        .radius = template.radius,
        .units = &.{},
    };
    const found = switch (try targeting.aimUsing(&reader, shot)) {
        .refused => return none,
        .aimed => |aimed| aimed,
    };
    const model = switch (targeting.aimModel(&reader, found, shot.target, shot.target_model)) {
        .refused => return none,
        .model => |model| model,
    };
    const carried = reader.loadout(shot.unit);
    if (shot.weapon >= carried.count) return none;
    if (!targeting.isBlast(&carried.weapons[shot.weapon])) return none;
    const weapon = carried.weapons[shot.weapon].weapon;
    const primary: Event.ModelRef = .{ .unit = shot.target, .model = model };
    const at = template.placement(&reader, primary, shot.template_at) orelse return none;
    const under = try template.cover(&reader, at, .{ .weapon = .{
        .primary = primary,
        .target = weapon.target,
    } });
    return coverOf(arena, under, at, shot.target);
}

fn coverOf(
    arena: Allocator,
    under: []const template.Covered,
    centre: geometry.Point,
    primary: ?ids.UnitId,
) Allocator.Error!BlastCover {
    const units = try arena.alloc(CoveredUnit, under.len);
    for (under, units) |held, *listed| {
        var models: std.ArrayList(ids.ModelIndex) = .empty;
        for (0..limits.unit_model_count_max) |bit| {
            if (held.models >> @intCast(bit) & 1 == 1) try models.append(arena, @intCast(bit));
        }
        listed.* = .{
            .unit = held.unit,
            .models = models.items,
            .spillover = primary != null and primary.? != held.unit,
        };
    }
    return .{ .centre = centre, .radius = template.radius, .units = units };
}
