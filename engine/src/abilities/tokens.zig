//! The tokens abilities set and move (rules 7.3.1).

const std = @import("std");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const token_file = @import("../token.zig");
const reader_file = @import("reader.zig");
const Ctx = @import("ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Token = token_file.Token;
const circleOf = reader_file.circleOf;

/// The radius of each kind's token in 1/100 inch; null while the data does not give it, so no
/// ability can set that kind yet.
const radii: std.enums.EnumArray(Token.Kind, ?i32) = .initFill(null);

/// What the distance in an ability's text is measured from.
pub const Anchor = union(enum) {
    /// Any Model of the Unit.
    unit: ids.UnitId,
    model: Event.ModelRef,
    token: u16,
    /// A stretch of table edge, such as an Entry Edge.
    edge: geometry.Segment,
};

/// Distances in 1/100 inch, edge to edge.
pub const Reach = union(enum) {
    within: i32,
    wholly_within: i32,
    /// Not for an `edge` anchor.
    base_contact,
};

/// What an ability's text asks of the spot a token goes to.
pub const Rule = struct {
    /// "In an unoccupied space": no Model, token or IMPASSABLE terrain under it.
    unoccupied: bool = false,
    /// `reach` of any one of these is enough; with none, anywhere on the battlefield.
    anchors: []const Anchor = &.{},
    reach: Reach = .{ .within = 0 },
    /// A Unit that needs Line of Sight to the spot, where the text asks for it (rules 10.1).
    seen_by: ?ids.UnitId = null,
    /// The token being moved, which does not occupy its own space.
    moving: ?u16 = null,
};

pub fn radius(kind: Token.Kind) ?i32 {
    return radii.get(kind);
}

/// Why a token cannot be set as `circle`, or null. Elevation restricts nothing (FAQ).
pub fn placeable(reader: *const Reader, circle: geometry.Circle, rule: Rule) ?Rejection {
    if (!whollyOnBattlefield(reader.view, circle)) return .end_illegal;
    if (rule.unoccupied and occupied(reader, circle, rule.moving)) return .end_illegal;
    if (!anchored(reader, circle, rule)) return .target_out_of_range;
    if (rule.seen_by) |unit| {
        if (!sees(reader, unit, circle)) return .target_not_visible;
    }
    return null;
}

/// The lowest id no token in play has, so a removed token's id is used again. Only after
/// `refusal` found room.
pub fn nextId(view: *const GameView) u16 {
    for (0..token_file.tokens_max) |id| {
        if (find(view, @intCast(id)) == null) return @intCast(id);
    }
    unreachable;
}

/// Why `added` more tokens cannot be set, or null. An ability that sets tokens asks this in its
/// `check`: `Ctx.addToken` past the limit adds nothing and tells nobody.
pub fn refusal(view: *const GameView, added: u8) ?Rejection {
    if (view.tokens.len + added > token_file.tokens_max) return .too_many_tokens;
    return null;
}

/// Whether `to` is a legal spot is the ability's `check` (`placeable`, with `Rule.moving`).
pub fn moveToken(ctx: *Ctx, id: u16, to: geometry.Circle) Exec.Error!void {
    const held = find(ctx.exec.view(), id) orelse return;
    // A token keeps its size.
    std.debug.assert(held.circle.radius == to.radius);
    try ctx.exec.emit(.{ .token_moved = .{ .id = id, .circle = to } });
}

/// Rules 7.4: a Destroyed Unit's tokens go with it, unless STAY IN PLAY or its text keeps them.
pub fn removedWithMaker(token: Token) bool {
    return !token.stay_in_play and !token.survives_destruction;
}

fn find(view: *const GameView, id: u16) ?Token {
    for (view.tokens) |held| {
        if (held.id == id) return held;
    }
    return null;
}

fn whollyOnBattlefield(view: *const GameView, circle: geometry.Circle) bool {
    const centre = circle.centre;
    if (centre.x < circle.radius or centre.x > view.map.width - circle.radius) return false;
    return centre.y >= circle.radius and centre.y <= view.map.height - circle.radius;
}

fn occupied(reader: *const Reader, circle: geometry.Circle, moving: ?u16) bool {
    const board = reader.loadBoard();
    for (board.bodies) |body| {
        if (geometry.circlesOverlap(circle, body.circle)) return true;
    }
    for (reader.view.tokens) |held| {
        if (held.id != moving and geometry.circlesOverlap(circle, held.circle)) return true;
    }
    for (reader.view.map.terrain, 0..) |piece, id| {
        if (!geometry.isImpassable(piece) or !board.isPresent(@intCast(id))) continue;
        if (geometry.polygon.circleOverlaps(piece.footprint, circle)) return true;
    }
    return false;
}

fn anchored(reader: *const Reader, circle: geometry.Circle, rule: Rule) bool {
    for (rule.anchors) |anchor| {
        const reached = switch (anchor) {
            .unit => |id| reachesUnit(reader, circle, id, rule.reach),
            .model => |ref| reachesModel(reader, circle, ref, rule.reach),
            .token => |id| if (find(reader.view, id)) |held|
                reaches(circle, held.circle, rule.reach)
            else
                false,
            .edge => |stretch| reachesEdge(circle, stretch, rule.reach),
        };
        if (reached) return true;
    }
    return rule.anchors.len == 0;
}

fn reachesUnit(reader: *const Reader, circle: geometry.Circle, id: ids.UnitId, reach: Reach) bool {
    const unit = reader.view.findUnit(id) orelse return false;
    if (!unit.onBattlefield()) return false;
    for (unit.models) |model| {
        if (reaches(circle, circleOf(model), reach)) return true;
    }
    return false;
}

fn reachesModel(
    reader: *const Reader,
    circle: geometry.Circle,
    ref: Event.ModelRef,
    reach: Reach,
) bool {
    const unit = reader.view.findUnit(ref.unit) orelse return false;
    if (!unit.onBattlefield() or ref.model >= unit.models.len) return false;
    return reaches(circle, circleOf(unit.models[ref.model]), reach);
}

fn reaches(circle: geometry.Circle, from: geometry.Circle, reach: Reach) bool {
    return switch (reach) {
        .within => |distance| geometry.circlesWithin(circle, from, distance),
        .wholly_within => |distance| geometry.circleWhollyWithin(circle, from, distance),
        .base_contact => geometry.inBaseContact(circle, from),
    };
}

fn reachesEdge(circle: geometry.Circle, stretch: geometry.Segment, reach: Reach) bool {
    const centre_distance_max = switch (reach) {
        .within => |distance| distance + circle.radius,
        .wholly_within => |distance| distance - circle.radius,
        .base_contact => unreachable,
    };
    if (centre_distance_max < 0) return false;
    return geometry.int_math.pointSegmentWithin(circle.centre, stretch, centre_distance_max);
}

fn sees(reader: *const Reader, unit: ids.UnitId, circle: geometry.Circle) bool {
    const board = reader.loadBoard();
    const spot: geometry.Viewpoint = .{ .circle = circle, .size = 0, .flying = false };
    for (board.bodies) |body| {
        if (body.unit != unit) continue;
        if (geometry.line_of_sight.visible(board, body.viewpoint(), spot)) return true;
    }
    return false;
}
