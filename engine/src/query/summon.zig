//! Previews of a Unit that comes into the game by an ability's path: a SUMMON or MORPH beside
//! the acting Unit, and a Unit a card sets (R-127). The Leading Model of the new Unit is the
//! Leader (`abilities/summon.zig`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const abilities = @import("../abilities.zig");
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const data = @import("data");
const followers_action = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const morph = @import("../abilities/morph.zig");
const movement_action = @import("../actions/movement.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const summon = @import("../abilities/summon.zig");
const surprise = @import("../abilities/terran/summoned.zig");
const movement = @import("movement.zig");
const scene = @import("scene.zig");
const Unit = @import("../unit.zig").Unit;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;
const Zone = geometry.measure.Zone;

/// The Base of the Unit `ability` brings in by its path, or null.
pub fn baseOf(reader: *const Reader, ability: data.AbilityId) ?geometry.Base {
    const profile = switch (reader.lookup(ability).path_rule) {
        .summon, .morph => |profile| profile,
        .set_unit => |set| set.profile,
        .move, .place, .none => return null,
    };
    return base_size.baseOf(content.unitProfile(reader.view.rules_version, profile));
}

/// The Unit an ability's arrival creates or sets, for the web to size it by.
pub const Arrival = struct {
    profile: data.UnitProfileId,
    models: u8,
};

/// The Unit `ability` of `unit` brings into the game or sets by an answer: a SUMMON, MORPH or
/// card-set Unit is new, and an answer sets the Unit that owns it, or Nova (Surprise!). Null for
/// any other ability.
pub fn arrivalOf(reader: *const Reader, ability: data.AbilityId, unit: ids.UnitId) ?Arrival {
    const written = reader.lookup(ability);
    const version = reader.view.rules_version;
    switch (written.path_rule) {
        .summon, .morph => |profile| {
            const card = content.unitProfile(version, profile);
            const models: u8 = if (written.path_rule == .morph) 1 else card.composition[0].models;
            return .{ .profile = profile, .models = models };
        },
        .set_unit => |set| {
            const card = content.unitProfile(version, set.profile);
            return .{ .profile = set.profile, .models = card.composition[0].models };
        },
        .move, .place, .none => {},
    }
    const set = switch (written.answer_path) {
        .none => return null,
        .near_owner => surprise.surprisedNova(reader, unit) orelse return null,
        .at_token, .near_token => unit,
    };
    const found = reader.view.findUnit(set) orelse return null;
    return .{ .profile = found.profile, .models = @intCast(found.models.len) };
}

/// What the end of the new Unit's Leading Model must meet, as `summon.summon`, `morph.morph` and
/// `summon.setUnit` ask it.
pub const Setting = struct {
    reader: *const Reader,
    leader: *const movement.Leader,
    /// The acting Unit.
    parent: *const Unit,
    move: movement.Move,
    way: movement.Way,
    /// The enemy's Zones of Influence; null where they cannot be told, so no end is allowed.
    zones: ?[]const Zone,
    /// The game refuses the new Unit wherever it is set (no room, no Supply), which a MORPH,
    /// swapping a Unit for one, does not meet.
    crowded: bool,

    pub fn init(
        reader: *const Reader,
        leader_at: *const movement.Leader,
        move: movement.Move,
        way: movement.Way,
    ) Allocator.Error!Setting {
        const parent = reader.view.findUnit(move.unit).?;
        const none: []const Zone = &.{};
        return .{
            .reader = reader,
            .leader = leader_at,
            .parent = parent,
            .crowded = way != .morph and
                summon.stateRefusal(reader, leader_at.unit.*) != null,
            .move = move,
            .way = way,
            // A MORPH keeps out of Engagement Range only, which the end rule has.
            .zones = if (way == .morph)
                none
            else
                try movement_action.enemyZones(reader.arena, reader.view, parent.owner),
        };
    }

    pub fn rule(setting: Setting) movement_rules.EndRule {
        const zones = setting.zones orelse return .move;
        return if (setting.way == .morph) .move else .{ .deploy = zones };
    }

    /// Whether the Leading Model may be set with its centre at `to`.
    pub fn allows(setting: Setting, to: Point) bool {
        if (setting.zones == null or setting.crowded) return false;
        const obstacles = &setting.leader.obstacles;
        if (!scene.onBattlefield(obstacles.board.battlefield, to)) return false;
        const circle = obstacles.mover.at(to);
        const view = setting.reader.view;
        const owner = setting.parent.owner;
        switch (setting.way) {
            .summon => if (!summon.touchesAny(setting.parent, circle)) return false,
            .morph => {
                if (!summon.touchesAny(setting.parent, circle)) return false;
                if (summon.enemyNear(view, owner, circle, morph.enemy_distance)) return false;
            },
            .set_unit => |set| {
                if (!setting.checked(to)) return false;
                const distance = set.rule.enemy_distance_more_than;
                // ponytail: the Leading Model only; every such Unit has one Model.
                if (distance > 0 and summon.enemyNear(view, owner, circle, distance)) return false;
            },
            else => unreachable,
        }
        return movement_rules.modelEndpointLegal(obstacles, setting.rule(), to);
    }

    /// The ability's own `check` accepts the end.
    fn checked(setting: Setting, to: Point) bool {
        const ability = setting.move.ability.?;
        const written = setting.reader.lookup(ability);
        // ponytail: these checks read no owner, so the acting Unit stands for it.
        const use: abilities.Use = .{
            .player = setting.parent.owner,
            .owner = .{ .unit = setting.move.unit },
            .ability = ability,
            .acting_unit = setting.move.unit,
            .targets = &.{},
            .paid = 1,
            .path = .{ .to = to },
        };
        return written.check.?(setting.reader, use) == null;
    }
};

fn profileOf(way: movement.Way) data.UnitProfileId {
    return switch (way) {
        .summon, .morph => |profile| profile,
        .set_unit => |set| set.profile,
        else => unreachable,
    };
}

/// The new Unit, as its resolve makes it, staged at `move.to` as Confirm stages it.
pub fn leader(
    reader: *const Reader,
    move: movement.Move,
    way: movement.Way,
) movement.Error!movement.Leader {
    const view = reader.view;
    const parent = try scene.deployedUnit(view, move.unit);
    const profile = profileOf(way);
    const card = content.unitProfile(view.rules_version, profile);
    const count: u8 = if (way == .morph) 1 else card.composition[0].models;
    if (move.leader >= count) return error.UnknownModel;
    const by = if (way == .summon) move.unit else null;
    var made = summon.newUnit(view, parent.owner, profile, count, by);
    if (way == .morph) {
        made.summoned_by = null;
        made.morphed = true;
    }
    const scratch = try movement.ownScratch(reader);
    const staged = try followers_action.stageNewIn(reader, scratch, made, move.leader, move.to);
    return .ofStaged(&staged);
}

pub fn judge(
    reader: *const Reader,
    at: *const movement.Leader,
    move: movement.Move,
    way: movement.Way,
) Allocator.Error!movement.MoveCheck {
    const setting: Setting = try .init(reader, at, move, way);
    // Set, not moved: there is no way to name.
    const waypoints = move.waypoints orelse &.{};
    const legal = waypoints.len == 0 and setting.allows(move.to);
    return .{
        .problem = if (legal) null else .end_illegal,
        .path = try reader.arena.dupe(Point, &.{ move.to, move.to }),
        .length = 0,
    };
}

/// How far from a Model of the acting Unit the new Model's centre can be and still touch it.
pub fn spanOf(setting: Setting) i32 {
    var most: i32 = 0;
    for (setting.parent.models) |own| most = @max(most, own.base.reach());
    const mover = setting.leader.obstacles.mover;
    return most + mover.reach() + geometry.limits.base_contact_gap_max;
}

/// Whether `to` is where the new Model could touch `own` at all: past overlapping, short of the
/// farthest touch. Cheap, so the scan keeps its `allows` for the ring.
fn mayTouch(setting: Setting, own: geometry.Base, from: Point, to: Point) bool {
    const mover = setting.leader.obstacles.mover;
    // Not `mover.radius`: that is a cross's reach (`Base.pathRadius`), past its closest touch.
    const narrow = if (mover.base) |base| narrowest(base) else mover.radius;
    const inner = narrowest(own) + narrow;
    const outer = own.reach() + mover.reach() + geometry.limits.base_contact_gap_max;
    const away = geometry.int_math.distanceSquared(from, to);
    return away >= @as(i64, inner) * inner and away <= @as(i64, outer) * outer;
}

/// The centre's nearest edge, whichever way the Base faces.
fn narrowest(base: geometry.Base) i32 {
    return switch (base) {
        .circle => |plain| plain.radius,
        .oval, .cross => |capsule| capsule.radius,
    };
}

/// Every point, to 1/100 inch, the new Model may be set on.
// ponytail: scans the box round each Model, `allows` only on the ring where `mayTouch`: the
// scan is Models x (2 span)^2 cheap tests, 166 ms in a debug test for 6 Models before the
// ring test. Scan coarse and refine near the best if a Unit of dozens of Models ever summons.
pub fn legalEnds(arena: Allocator, setting: Setting) Allocator.Error![]const Point {
    var found: std.ArrayList(Point) = .empty;
    var ends: Ends = .init(setting);
    while (ends.next()) |to| try found.append(arena, to);
    return found.items;
}

/// Walks the legal ends one at a time, so a snap keeps none of them.
const Ends = struct {
    setting: Setting,
    span: i32,
    model: usize = 0,
    dx: i32,
    dy: i32,

    fn init(setting: Setting) Ends {
        const span = spanOf(setting);
        return .{ .setting = setting, .span = span, .dx = -span, .dy = -span };
    }

    fn next(ends: *Ends) ?Point {
        const models = ends.setting.parent.models;
        while (ends.model < models.len) {
            const own = models[ends.model];
            const from = own.position;
            const to: Point = .{ .x = from.x + ends.dx, .y = from.y + ends.dy };
            ends.dx += 1;
            if (ends.dx > ends.span) {
                ends.dx = -ends.span;
                ends.dy += 1;
            }
            if (ends.dy > ends.span) {
                ends.dy = -ends.span;
                ends.model += 1;
            }
            if (!mayTouch(ends.setting, own.base, from, to)) continue;
            if (ends.setting.allows(to)) return to;
        }
        return null;
    }
};

/// The legal end nearest `to`.
pub fn nearest(setting: Setting, to: Point) ?Point {
    var ends: Ends = .init(setting);
    var best: ?Point = null;
    var away: i64 = std.math.maxInt(i64);
    while (ends.next()) |end| {
        const distance = geometry.int_math.distanceSquared(to, end);
        if (distance >= away) continue;
        away = distance;
        best = end;
    }
    return best;
}
