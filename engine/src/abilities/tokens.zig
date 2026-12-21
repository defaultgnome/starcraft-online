//! The tokens abilities set and move (rules 7.3.1).

const std = @import("std");
const builtin = @import("builtin");
const data = @import("data");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const owners = @import("owner.zig");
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
const log = std.log.scoped(.abilities);

pub const tokens_max = token_file.tokens_max;

fn round(diameter_mm: u8) ?geometry.Base {
    return .{ .circle = .{ .radius = geometry.baseRadiusFromMillimetres(diameter_mm) } };
}

/// The Base of each kind's token; null while the data does not give it, so no ability can set
/// that kind yet. Force Wall is a 100 x 40 mm oval (R-193, R-195).
const bases: std.enums.EnumArray(Token.Kind, ?geometry.Base) = .initDefault(
    @as(?geometry.Base, null),
    .{
        .faction_indicator = round(28),
        .creep_tumor = round(28),
        .shade = round(40),
        .corrosive_bile = round(28),
        .force_field = round(80),
        .force_wall = .{ .oval = .{
            .radius = geometry.baseRadiusFromMillimetres(40),
            .half_spine = geometry.baseRadiusFromMillimetres(100) -
                geometry.baseRadiusFromMillimetres(40),
        } },
        .ravager_burrow = round(28),
        .dark_swarm = round(28),
        .psionic_storm = round(28),
        .bile_bomb = round(28),
        // ponytail: the card prints no size; R-204 sets it at 28 mm.
        .fire_wall = round(28),
    },
);

/// What the distance in an ability's text is measured from.
pub const Anchor = union(enum) {
    /// Any Model of the Unit.
    unit: ids.UnitId,
    model: Event.ModelRef,
    token: u16,
    /// A stretch of table edge, such as an Entry Edge.
    edge: geometry.Segment,
};

/// How close to an Anchor. Distances in 1/100 inch, edge to edge.
pub const Proximity = union(enum) {
    within: i32,
    wholly_within: i32,
    /// Not for an `edge` anchor.
    base_contact,
};

/// What an ability's text asks of the spot a token goes to.
pub const Rule = struct {
    /// "In an unoccupied space": no Model, token or IMPASSABLE terrain under it.
    unoccupied: bool = false,
    /// `proximity` to any one of these is enough; with none, anywhere on the battlefield.
    anchors: []const Anchor = &.{},
    proximity: Proximity = .{ .within = 0 },
    /// A Unit that needs Line of Sight to the spot, where the text asks for it (rules 10.1).
    seen_by: ?ids.UnitId = null,
    /// The token being moved, which does not occupy its own space.
    moving: ?u16 = null,
};

/// Tests only: every kind's radius, so the abilities that set tokens run before the data gives
/// their sizes.
pub var test_radius: if (builtin.is_test) ?i32 else void =
    if (builtin.is_test) null else {};

/// What a token of `kind` is set as; null while the data gives no size.
pub fn base(kind: Token.Kind) ?geometry.Base {
    if (builtin.is_test) {
        if (test_radius) |sized| return .{ .circle = .{ .radius = sized } };
    }
    return dataBase(kind);
}

/// `base` as the data has it, which can be asked at compile time.
pub fn dataBase(kind: Token.Kind) ?geometry.Base {
    return bases.get(kind);
}

/// Half the token's width: the radius of a round token. For an oval it is not the footprint
/// (that reaches farther along the spine), so callers that measure a footprint use `base`.
pub fn radius(kind: Token.Kind) ?i32 {
    return (base(kind) orelse return null).pathRadius();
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

/// `token` with what its owner's cards give it. Living Glob of Tissue: "Creep Tumor tokens
/// have STAY IN PLAY and DISPLACEMENT" (R-148).
pub fn underCardRules(view: *const GameView, token: Token) Token {
    var ruled = token;
    if (token.kind != .creep_tumor) return ruled;
    for (view.players[token.owner].cards) |held| {
        for (owners.cardAbilities(view.rules_version, held.card)) |text| {
            if (text.id != .living_glob_of_tissue and text.id != .stukovs_creep) continue;
            ruled.stay_in_play = true;
            ruled.displacement = true;
        }
    }
    return ruled;
}

/// An id no token of this game has had: a Command may still name a removed one. Ability code
/// gets its ids from `Ctx.addToken`; this is for hook files and tests that apply events.
pub fn nextId(view: *const GameView) u16 {
    return view.token_id_next;
}

/// Why `added` more tokens cannot be set, or null. An ability that sets tokens asks this in its
/// `check`: `Ctx.addToken` past the limit refuses the command, with the same reason.
pub fn refusal(view: *const GameView, added: u8) ?Rejection {
    if (view.tokens.len + added > token_file.tokens_max) return .too_many_tokens;
    return null;
}

/// Whether `to` is a legal spot is the ability's `check` (`placeable`, with `Rule.moving`).
pub fn moveToken(ctx: *Ctx, id: u16, to: geometry.Circle) Exec.Error!void {
    const held = ctx.exec.view().findToken(id) orelse return;
    // A token keeps its size and shape; its facing may change.
    std.debug.assert(std.meta.eql(held.circle.base(), to.base()));
    try ctx.exec.emit(.{ .token_moved = .{ .id = id, .circle = to } });
}

/// Takes a token off, with what its text leaves behind. Every removal that may meet a Bile Bomb
/// goes through here.
pub fn remove(exec: *Exec, token: Token) Exec.Error!void {
    try exec.emit(.{ .token_removed = .{ .id = token.id } });
    // Bombard: "When the Bile Bomb token is about to be removed".
    if (token.kind == .bile_bomb) try leaveTumor(exec, token);
}

/// The Creep Tumor in Base contact with where a Bile Bomb was. The bomb is off already, so the
/// limit of tokens in a game has room.
fn leaveTumor(exec: *Exec, bomb: Token) Exec.Error!void {
    std.debug.assert(exec.view().tokens.len < token_file.tokens_max);
    const reader = exec.reader();
    // R-144
    const circle = tumorSpot(&reader, bomb.circle) orelse {
        log.warn("no Creep Tumor fits beside Bile Bomb token {d}", .{bomb.id});
        return;
    };
    try exec.emit(.{ .token_added = underCardRules(exec.view(), .{
        .id = nextId(exec.view()),
        .kind = .creep_tumor,
        .owner = bomb.owner,
        .from_unit = null,
        .circle = circle,
    }) });
}

fn tumorSpot(reader: *const Reader, bomb: geometry.Circle) ?geometry.Circle {
    const size = radius(.creep_tumor) orelse return null;
    const contact = geometry.contact_spots;
    for (0..contact.direction_count) |index| {
        const centre = contact.touching(bomb, size, @intCast(index));
        const circle: geometry.Circle = .{ .centre = centre, .radius = size };
        if (placeable(reader, circle, .{}) == null) return circle;
    }
    return null;
}

/// The token `player`'s `ability` set, or null.
pub fn setBy(view: *const GameView, player: ids.PlayerId, ability: data.AbilityId) ?u16 {
    for (view.tokens) |token| {
        if (token.owner == player and token.ability == ability) return token.id;
    }
    return null;
}

/// The token of `kind` that `unit` made, or null.
pub fn madeBy(view: *const GameView, kind: Token.Kind, unit: ids.UnitId) ?u16 {
    for (view.tokens) |token| {
        if (token.kind == kind and token.from_unit == unit) return token.id;
    }
    return null;
}

/// Rules 7.4: a Destroyed Unit's tokens go with it, unless STAY IN PLAY or its text keeps them.
pub fn removedWithMaker(token: Token) bool {
    return !token.stay_in_play and !token.survives_destruction;
}

fn whollyOnBattlefield(view: *const GameView, circle: geometry.Circle) bool {
    return geometry.shapes.insideBattlefield(circle, view.map.width, view.map.height);
}

fn occupied(reader: *const Reader, circle: geometry.Circle, moving: ?u16) bool {
    const board = reader.loadBoard();
    for (board.bodies) |body| {
        if (geometry.circlesOverlap(circle, body.circle)) return true;
    }
    for (reader.view.tokens) |held| {
        // Rules 7.3.2: a Faction Indicator is a marker, which occupies nothing.
        if (held.kind == .faction_indicator) continue;
        if (held.id != moving and geometry.circlesOverlap(circle, held.circle)) return true;
    }
    const terrain = reader.view.map.terrain;
    for (terrain, 0..) |piece, id| {
        if (!board.isPresent(@intCast(id))) continue;
        if (!geometry.isImpassable(terrain, @intCast(id))) continue;
        if (geometry.polygon.circleOverlaps(piece.footprint, circle)) return true;
    }
    return false;
}

fn anchored(reader: *const Reader, circle: geometry.Circle, rule: Rule) bool {
    for (rule.anchors) |anchor| {
        const reached = switch (anchor) {
            .unit => |id| nearUnit(reader, circle, id, rule.proximity),
            .model => |ref| nearModel(reader, circle, ref, rule.proximity),
            .token => |id| if (reader.view.findToken(id)) |held|
                near(circle, held.circle, rule.proximity)
            else
                false,
            .edge => |stretch| nearEdge(circle, stretch, rule.proximity),
        };
        if (reached) return true;
    }
    return rule.anchors.len == 0;
}

fn nearUnit(
    reader: *const Reader,
    circle: geometry.Circle,
    id: ids.UnitId,
    proximity: Proximity,
) bool {
    const unit = reader.view.findUnit(id) orelse return false;
    if (!unit.onBattlefield()) return false;
    for (unit.models) |model| {
        if (near(circle, circleOf(model), proximity)) return true;
    }
    return false;
}

fn nearModel(
    reader: *const Reader,
    circle: geometry.Circle,
    ref: Event.ModelRef,
    proximity: Proximity,
) bool {
    const unit = reader.view.findUnit(ref.unit) orelse return false;
    if (!unit.onBattlefield() or ref.model >= unit.models.len) return false;
    return near(circle, circleOf(unit.models[ref.model]), proximity);
}

fn near(circle: geometry.Circle, from: geometry.Circle, proximity: Proximity) bool {
    return switch (proximity) {
        .within => |distance| geometry.circlesWithin(circle, from, distance),
        .wholly_within => |distance| geometry.circleWhollyWithin(circle, from, distance),
        .base_contact => geometry.inBaseContact(circle, from),
    };
}

// Only a round token is measured from an edge (the Creep Tumor spread from an Entry Edge), so
// the radius is its whole reach.
fn nearEdge(circle: geometry.Circle, stretch: geometry.Segment, proximity: Proximity) bool {
    std.debug.assert(circle.half_spine == 0);
    const centre_distance_max = switch (proximity) {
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
