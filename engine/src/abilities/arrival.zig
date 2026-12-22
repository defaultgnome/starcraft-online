//! Arrival: the ways a Unit deploys other than from its own Entry Edge (rules 8.5.5). The ability
//! that allows one (`Ability.arrive`) is printed, available and paid for inside the Deploy
//! command, and says on what terms. A Faction Indicator's arrival comes at the End of the Round,
//! from the ability that set the indicator (`deployAtIndicator`).

const std = @import("std");
const base_size = @import("../base_size.zig");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const aim = @import("aim.zig");
const availability = @import("availability.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const displacement = @import("../actions/displacement.zig");
const expiry = @import("expiry.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const movement = @import("../actions/movement.zig");
const notify = @import("notify.zig");
const owners = @import("owner.zig");
const payment = @import("payment.zig");
const player_file = @import("../player.zig");
const reactions = @import("../reactions.zig");
const reader_file = @import("reader.zig");
const redaction = @import("../view_redaction.zig");
const reserves = @import("reserves.zig");
const scene = @import("../query/scene.zig");
const supply = @import("../rules/supply.zig");
const tokens = @import("tokens.zig");
const Ctx = @import("ctx.zig").Ctx;
const DeployVia = command.DeployVia;
const EdgeRef = player_file.EdgeRef;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Trigger = @import("../trigger.zig").Trigger;
const Unit = @import("../unit.zig").Unit;
const Circle = geometry.Circle;
const Facing = geometry.Facing;
const Lookup = abilities.Lookup;
const Point = geometry.Point;
const UnitPath = command.Command.UnitPath;
const units_per_inch = geometry.limits.units_per_inch;
const log = std.log.scoped(.abilities);

/// What an ability allowing an arrival is asked about.
pub const Arrival = struct {
    player: ids.PlayerId,
    /// The Unit in Reserves.
    unit: ids.UnitId,
    via: DeployVia,
};

/// What a card's text says about one arrival. A field added here needs a default.
pub const Terms = struct {
    /// "More than X away from" / "not Within X of" any Enemy Model, for every Model, in 1/100
    /// inch; 0 adds nothing to the Engagement Range every Deploy keeps out of.
    enemy_distance_more_than: i32 = 0,
    /// PLACE (X) from the Unit or Entry Edge `via` names, in 1/100 inch; PLACE (0) is
    /// Base-to-Base contact (FAQ Phase Prism). Null is a Deploy move. `place_from` and
    /// `place_from_entry_edge` need one, `table_edge` takes none.
    place: ?i32 = null,
    /// "This Unit's Activation ends."
    ends_activation: bool = false,
    /// Phase Prism: the Unit placed from goes back to Reserves.
    returns_from_unit: bool = false,
    /// Infested Drop: the combined Supply that may arrive through the Unit `via` names each
    /// Round.
    supply_per_round_max: ?u8 = null,
    /// Pylon Warp Conduit: one Unit arrives through the Unit `via` names each Round.
    once_per_round: bool = false,
};

pub const Permit = union(enum) {
    refused: Rejection,
    allowed: Terms,
};

/// `movement.deploy` sends it each Deploy that names an arrival, once what every Deploy asks has
/// passed. The Deploy itself is refused or made before the ability is paid for: a refusal after
/// it leaves the events to `step` to drop.
pub fn arrive(
    exec: *Exec,
    unit: ids.UnitId,
    path: UnitPath,
) Exec.Error!?Rejection {
    const reader = exec.reader();
    const enabled, const limited = switch (judge(&reader, unit, path.via)) {
        .refused => |why| return why,
        .allowed => |allowed| .{ allowed.enabled, allowed.limited },
    };
    if (try comeIn(exec, unit, path, enabled.terms)) |why| return why;
    if (enemyNear(exec.view(), unit, enabled.terms.enemy_distance_more_than)) {
        return .deploy_refused;
    }
    try settle(exec, unit, path.via, enabled, limited);
    return null;
}

pub const Judged = union(enum) {
    refused: Rejection,
    /// `limited` is the ability whose Supply limit the arrival counts against.
    allowed: struct { enabled: Enabled, limited: Enabled },
};

/// Everything about an arrival that does not depend on where the Unit ends.
pub fn judge(reader: *const Reader, unit: ids.UnitId, via: DeployVia) Judged {
    const arriving = reader.unit(unit);
    const enabled = switch (enablerOf(reader, arriving, via)) {
        .refused => |why| return .{ .refused = why },
        .enabled => |enabled| enabled,
    };
    const through = switch (servingOf(reader, arriving, via)) {
        .refused => |why| return .{ .refused = why },
        .enabled => |serving| serving,
        .none => null,
    };
    // FAQ Zagara: using the Unit's Base as an Entry Edge uses its ability, and its limit.
    const limited = through orelse enabled;
    if (throughRefusal(reader, unit, via, limited)) |why| return .{ .refused = why };
    return .{ .allowed = .{ .enabled = enabled, .limited = limited } };
}

const Serving = union(enum) {
    refused: Rejection,
    enabled: Enabled,
    /// The arrival is not through a Unit serving as an Entry Edge.
    none,
};

/// The ability of the Unit `entry_unit` names that makes its Base an Entry Edge.
fn servingOf(
    reader: *const Reader,
    unit: *const Unit,
    via: DeployVia,
) Serving {
    if (via != .entry_unit) return .none;
    const anchor = reader.view.findUnit(via.entry_unit.unit).?;
    var refusal: ?Rejection = null;
    const asked: Asked = .{
        .reader = reader,
        .arrival = .{ .player = unit.owner, .unit = unit.id, .via = via },
        .owner = .{ .unit = anchor.id },
        .refusal = &refusal,
    };
    if (asked.ofUnit(anchor)) |serving| return .{ .enabled = serving };
    // A Unit no ability makes an Entry Edge is no place to arrive from.
    return .{ .refused = refusal orelse .target_illegal };
}

/// The Unit is on the battlefield: whatever waits on its arrival is offered, `via` naming how.
pub fn entered(exec: *Exec, unit: ids.UnitId, via: DeployVia) Exec.Error!void {
    const trigger: Trigger = .{ .entered_battlefield = .{ .unit = unit, .via = via } };
    try reactions.offer(exec, trigger);
    try notify.notify(exec, trigger);
}

/// Whether the Unit came in other than from its player's Entry Edge (Photon Overcharge). FAQ: a
/// Unit serving as an Entry Edge (Zagara, the Omega Worm) counts as the player's own.
pub fn otherThanOwnEdge(via: DeployVia) bool {
    return switch (via) {
        .entry_edge, .entry_unit => false,
        .table_edge, .place_from, .place_from_entry_edge, .faction_indicator => true,
    };
}

/// "At the End of the Round, Deploy one Ground Unit from Reserves in base-to-base contact with
/// this Faction Indicator" (FAQ: the others In Coherency outside enemy Engagement Range). A
/// refused one emits nothing and refuses the whole command (`Ctx.rejected`); the ability is
/// wasted when the player declines instead.
pub fn deployAtIndicator(
    ctx: *Ctx,
    unit: ids.UnitId,
    token: u16,
    path: command.LeaderPath,
) Ctx.Error!void {
    const sent: UnitPath = .{
        .unit = unit,
        .to = path.to,
        .leader = path.leader,
        .waypoints = path.waypoints,
        .followers = path.followers,
        .facing = path.facing,
        .follower_facings = path.follower_facings,
        .via = .{ .faction_indicator = .{ .token = token } },
    };
    // First: the geometry asserts on a point far off the battlefield.
    if (movement.pointsProblem(ctx.exec, sent)) |why| return ctx.refuse(why);
    if (indicatorRefusal(ctx.exec.view(), ctx.player, sent, token)) |why| return ctx.refuse(why);
    if (movement.deployProblem(ctx.exec, unit, sent)) |why| return ctx.refuse(why);
    if (try movement.deploySet(ctx.exec, unit, sent)) |why| return ctx.refuse(why);
    // Pushed aside first: what is left of the arrival waits for the answers (`Then.arrived`).
    const asked = try displacement.askNext(ctx.exec, unit, sent.leader, .{ .arrived = sent.via });
    if (asked) return;
    // A Deploy, not a PLACE: it ends as a Deploy move does (`followers.moveEnded`).
    if (ctx.exec.view().findUnit(unit).?.onBattlefield()) {
        const ended: Trigger = .{ .move_ended = .{
            .unit = unit,
            .action = .deploy,
            .leader = sent.leader,
        } };
        try notify.fireFrom(ctx, ended);
    }
    const trigger: Trigger = .{ .entered_battlefield = .{ .unit = unit, .via = sent.via } };
    try notify.fireFrom(ctx, trigger);
    return;
}

/// ComSat Station: until the End of the Round `player`'s Units cannot Deploy from `edge`, a
/// stretch of table edge that is no player's Entry Edge (R-113).
pub fn denyEdge(ctx: *Ctx, player: ids.PlayerId, edge: EdgeRef) Ctx.Error!void {
    const view = ctx.exec.view();
    if (!edge.fits(&view.map) or overlapsEntryEdge(view, edge)) return ctx.refuse(.target_illegal);
    if (view.players[player].edges_denied.len >= player_file.edges_denied_max) {
        log.warn("player {d}: no more than {d} edges denied a Round", .{
            player,
            player_file.edges_denied_max,
        });
        return ctx.refuse(.target_illegal);
    }
    try ctx.exec.emit(.{ .edge_denied = .{
        .player = player,
        .side = edge.side,
        .from = edge.from,
        .to = edge.to,
    } });
    return;
}

/// Whether another of the arriving Unit's player's Units (with `tag`, unless null) has
/// Deployed this Round, for the cards that allow one arrival a Round. One back in Reserves since
/// still did.
pub fn anotherDeployedThisRound(
    reader: *const Reader,
    arriving: ids.UnitId,
    tag: ?data.CombatTag,
) bool {
    const owner = reader.owner(arriving);
    for (reader.view.units) |unit| {
        if (unit.id == arriving or unit.owner != owner) continue;
        if (unit.deployed_round == 0 or unit.deployed_round != reader.view.round) continue;
        if (tag) |wanted| {
            if (!reader.hasTag(unit.id, wanted)) continue;
        }
        return true;
    }
    return false;
}

/// FAQ: only an ability that says it works in Reserves (Raiders Roll) lets a Unit there use
/// `ability`; the Unit's own passives say so.
pub fn usableInReserves(reader: *const Reader, unit: *const Unit, ability: data.AbilityId) bool {
    if (reader.lookup(ability).in_reserves) return true;
    var question: questions.Question = .{ .usable_in_reserves = .{
        .unit = unit.id,
        .ability = ability,
    } };
    asking.askOwn(reader, unit.id, &question);
    return question.usable_in_reserves.allowed;
}

/// A Faction Indicator may be set at the point `use` names: one more token fits, the whole circle
/// is on open ground, and no Enemy Model is within `enemy_distance` (1/100 inch) of it.
pub fn indicatorSpotRefusal(
    reader: *const Reader,
    use: abilities.Use,
    enemy_distance: i32,
) ?Rejection {
    const radius = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (aim.onePoint(reader, use)) |why| return why;
    if (aim.oneToken(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = radius };
    if (tokens.placeable(reader, circle, .{})) |why| return why;
    const near = reader.enemyModelWithin(use.player, circle, enemy_distance);
    return if (near) .end_illegal else null;
}

/// Closed Lists: a Unit using an ability in Reserves is shown to the opponent first, so that the
/// events of the use may name it (ADR-0012). It then must Deploy (`activation`).
pub fn revealInReserves(exec: *Exec, id: ids.UnitId) Exec.Error!void {
    const view = exec.view();
    if (view.roster != .closed) return;
    var unit = view.findUnit(id).?.*;
    if (!redaction.isHidden(&unit)) return;
    unit.revealed = true;
    try exec.emit(.{ .unit_revealed = unit });
    assert(!redaction.isHidden(exec.view().findUnit(id).?));
}

/// The ability that allows an arrival, and its terms.
pub const Enabled = struct {
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    terms: Terms,
};

const Found = union(enum) {
    refused: Rejection,
    enabled: Enabled,
};

/// The first ability `via`'s enabler prints that allows this arrival; else why the first one
/// that could did not.
fn enablerOf(
    reader: *const Reader,
    unit: *const Unit,
    via: DeployVia,
) Found {
    const view = reader.view;
    if (viaProblem(reader, unit, via)) |why| return .{ .refused = why };
    const owner = enablerOwner(via).?;
    var refusal: ?Rejection = null;
    const asked: Asked = .{
        .reader = reader,
        .arrival = .{ .player = unit.owner, .unit = unit.id, .via = via },
        .owner = owner,
        .refusal = &refusal,
    };
    switch (owner) {
        .card => |index| {
            const cards = view.players[unit.owner].cards;
            if (index >= cards.len) return .{ .refused = .not_eligible_now };
            const texts = owners.cardAbilities(view.rules_version, cards[index].card);
            if (asked.first(texts)) |enabled| return .{ .enabled = enabled };
        },
        .unit => |id| {
            // The arriving Unit's own ability, or that of the Unit it arrives through.
            if (id != unit.id and id != viaUnit(via)) return .{ .refused = .not_eligible_now };
            if (asked.ofUnit(view.findUnit(id).?)) |enabled| return .{ .enabled = enabled };
        },
    }
    return .{ .refused = refusal orelse .not_eligible_now };
}

const Asked = struct {
    reader: *const Reader,
    arrival: Arrival,
    owner: command.AbilityOwner,
    /// The first refusal heard, for when none allows the arrival.
    refusal: *?Rejection,

    /// What the Unit's card and the upgrades it took print.
    fn ofUnit(asked: Asked, by: *const Unit) ?Enabled {
        const profile = content.unitProfile(asked.reader.view.rules_version, by.profile);
        if (asked.first(profile.abilities)) |enabled| return enabled;
        for (profile.upgrades) |upgrade| {
            const text = upgrade.ability orelse continue;
            if (std.mem.findScalar(data.UpgradeId, by.upgrades, upgrade.id) == null) continue;
            if (asked.first(&.{text})) |enabled| return enabled;
        }
        return null;
    }

    fn first(asked: Asked, texts: []const data.AbilityText) ?Enabled {
        for (texts) |text| {
            const written = asked.reader.lookup(text.id);
            if (!written.implemented) continue;
            const allows = written.arrive orelse continue;
            const permit: Permit = if (availabilityRefusal(asked, text)) |why|
                .{ .refused = why }
            else
                allows(asked.reader, asked.arrival);
            switch (permit) {
                .refused => |why| {
                    if (asked.refusal.* == null) asked.refusal.* = why;
                },
                .allowed => |terms| return .{
                    .owner = asked.owner,
                    .ability = text.id,
                    .terms = terms,
                },
            }
        }
        return null;
    }
};

/// A passive allows whenever its text applies. An Active Ability is one of the Phase, not used
/// up, and costs nothing but its card: the Deploy names no cards to pay with.
fn availabilityRefusal(asked: Asked, printed: data.AbilityText) ?Rejection {
    if (printed.kind != .active) return null;
    const view = asked.reader.view;
    if (printed.phase != .any and !std.mem.eql(u8, @tagName(printed.phase), @tagName(view.phase))) {
        return .ability_wrong_phase;
    }
    const acting = view.findUnit(asked.arrival.unit).?;
    if (availability.usedUp(view, asked.arrival.player, acting, asked.owner, printed)) {
        return .ability_used_up;
    }
    const cost = printed.cost orelse return null;
    if (cost != .amount or cost.amount > 0) return .cost_unpaid;
    return null;
}

/// What `via` names must be there before any ability is asked about it.
fn viaProblem(reader: *const Reader, unit: *const Unit, via: DeployVia) ?Rejection {
    const view = reader.view;
    switch (via) {
        .entry_edge => unreachable,
        // Only the ability that set it deploys there, at the End of the Round.
        .faction_indicator => return .not_eligible_now,
        .table_edge => |edge| if (!edge.edge.fits(&view.map)) return .deploy_refused,
        .place_from_entry_edge => {},
        .place_from, .entry_unit => |from| {
            const anchor = view.findUnit(from.unit) orelse return .unit_not_found;
            if (anchor.owner != unit.owner) {
                // Saying it is not theirs would confirm a hidden Unit exists (ADR-0012).
                const hidden = view.roster == .closed and redaction.isHidden(anchor);
                return if (hidden) .unit_not_found else .target_illegal;
            }
            if (from.unit == unit.id) return .target_illegal;
            if (!anchor.onBattlefield()) return .unit_in_reserves;
            // FAQ Rapid Reinforcements: never from a Structure.
            const structure = reserves.isBiologicalStructure(reader, from.unit) or
                reader.isStructure(from.unit);
            if (via == .place_from and structure) {
                return .target_illegal;
            }
        },
    }
    return null;
}

/// Infested Drop's limit on the Supply arriving through one Unit each Round.
fn throughRefusal(
    reader: *const Reader,
    unit: ids.UnitId,
    via: DeployVia,
    enabled: Enabled,
) ?Rejection {
    if (enabled.terms.once_per_round) {
        const used = viaUnit(via) orelse return .not_eligible_now;
        if (supplyThrough(reader, used, enabled.ability) > 0) return .ability_used_up;
    }
    const supply_max = enabled.terms.supply_per_round_max orelse return null;
    const through = viaUnit(via) orelse return .not_eligible_now;
    const total = supplyThrough(reader, through, enabled.ability) + supply.poolSupply(reader, unit);
    return if (total > supply_max) .not_enough_supply else null;
}

/// Kept on the Unit arrived through, in an Effect of the ability that lasts the Round.
fn supplyThrough(reader: *const Reader, through: ids.UnitId, ability: data.AbilityId) u32 {
    const held = reader.findEffect(through, ability) orelse return 0;
    return switch (held.kind) {
        .ability_defined => |values| values[0],
        else => 0,
    };
}

/// Sets the Unit down or moves it in as `via` and the terms say.
fn comeIn(
    exec: *Exec,
    unit: ids.UnitId,
    path: UnitPath,
    terms: Terms,
) Exec.Error!?Rejection {
    const view = exec.view();
    return switch (path.via) {
        .entry_edge, .faction_indicator => unreachable,
        .table_edge => |via| {
            if (terms.place != null) return .not_eligible_now;
            if (tableEdgeRefusal(view, view.findUnit(unit).?.owner, via.edge)) |why| return why;
            const from = path.from orelse return .deploy_refused;
            const stretch = stretchOf(view, via.edge);
            const reach = baseAt(view, unit, from, null).reach();
            const entry = movement.entryAlong(stretch, reach, from);
            return movement.deployMove(exec, unit, path, entry);
        },
        .place_from => |via| {
            if (terms.place == null) return .not_eligible_now;
            return fromUnit(exec, unit, path, via.unit, terms.place);
        },
        .entry_unit => |via| fromUnit(exec, unit, path, via.unit, terms.place),
        .place_from_entry_edge => {
            const distance = terms.place orelse return .not_eligible_now;
            if (!nearOwnEntryEdge(view, unit, path.to, distance)) return .target_out_of_range;
            return movement.deploySet(exec, unit, path);
        },
    };
}

/// PLACE (X) from a Model of `from`; with no PLACE, a Deploy move starting in Base-to-Base
/// contact with one (the Unit's Base as the Entry Edge).
fn fromUnit(
    exec: *Exec,
    unit: ids.UnitId,
    path: UnitPath,
    from: ids.UnitId,
    place: ?i32,
) Exec.Error!?Rejection {
    const view = exec.view();
    const anchor = view.findUnit(from).?;
    if (place) |distance| {
        const set = baseAt(view, unit, path.to, path.facing);
        if (!nearAnyModel(anchor, set, distance)) return .target_out_of_range;
        return movement.deploySet(exec, unit, path);
    }
    const start = path.from orelse return .deploy_refused;
    if (!scene.onBattlefield(&view.map, start)) return .deploy_refused;
    const entering = baseAt(view, unit, start, null);
    if (!nearAnyModel(anchor, entering, 0)) return .deploy_refused;
    const board = exec.scratch.boardOf(view) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // The server's own view always loads.
        else => unreachable,
    };
    const reader = exec.reader();
    if (!levelWith(&reader, board, anchor, entering)) return .deploy_refused;
    return movement.deployMove(exec, unit, path, .{ .from = start, .edge = null });
}

/// FAQ: "Units may not deploy onto a different elevation level than the Unit they are deploying
/// from": the entering Base stands as high as a Model of `anchor` it touches.
pub fn levelWith(
    reader: *const Reader,
    board: *const geometry.Board,
    anchor: *const Unit,
    entering: Circle,
) bool {
    const flying = reader.hasTag(anchor.id, .flying);
    const height = geometry.elevation.standing(board, entering, false).effective_size;
    for (anchor.models) |model| {
        const touched = reader_file.circleOf(model);
        if (!geometry.inBaseContact(entering, touched)) continue;
        const stood = geometry.elevation.standing(board, touched, flying);
        if (stood.effective_size == height) return true;
    }
    return false;
}

/// Wholly Within `distance` of one of the Unit's Models; 0 is Base-to-Base contact.
pub fn nearAnyModel(anchor: *const Unit, circle: Circle, distance: i32) bool {
    const reach = std.math.clamp(distance, 0, geometry.limits.distance_query_max);
    for (anchor.models) |model| {
        const other = reader_file.circleOf(model);
        if (reach == 0) {
            if (geometry.inBaseContact(circle, other)) return true;
        } else if (geometry.circleWhollyWithin(circle, other, reach)) return true;
    }
    return false;
}

/// The Leading Model's Base, centred on `to`, Wholly Within `distance` of an own Entry Edge.
pub fn nearOwnEntryEdge(view: *const GameView, unit: ids.UnitId, to: Point, distance: i32) bool {
    const owner = view.findUnit(unit).?.owner;
    const deployment = view.deployment orelse return false;
    const colour = view.players[owner].colour orelse return false;
    const reach = distance - baseAt(view, unit, to, null).reach();
    if (reach < 0) return false;
    const card = content.deploymentCard(view.rules_version, deployment);
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        const stretch = geometry.measure.entryStretch(&view.map, edge);
        if (geometry.int_math.pointSegmentWithin(to, stretch, reach)) return true;
    }
    return false;
}

/// R-113: no stretch of an Entry Edge on the Deployment Card, and none denied to the player.
fn tableEdgeRefusal(view: *const GameView, player: ids.PlayerId, edge: EdgeRef) ?Rejection {
    if (view.deployment == null) return .not_eligible_now;
    if (overlapsEntryEdge(view, edge)) return .deploy_refused;
    for (view.players[player].edges_denied) |denied| {
        if (overlaps(denied, edge)) return .deploy_refused;
    }
    return null;
}

fn overlapsEntryEdge(view: *const GameView, edge: EdgeRef) bool {
    const deployment = view.deployment orelse return false;
    const card = content.deploymentCard(view.rules_version, deployment);
    for (card.entry_edges) |entry| {
        const stretch: EdgeRef = .{
            .side = entry.side,
            .from = @as(i32, entry.from_inches) * units_per_inch,
            .to = @as(i32, entry.to_inches) * units_per_inch,
        };
        if (overlaps(stretch, edge)) return true;
    }
    return false;
}

/// Sharing more than an end point.
fn overlaps(a: EdgeRef, b: EdgeRef) bool {
    return a.side == b.side and a.from < b.to and b.from < a.to;
}

pub fn stretchOf(view: *const GameView, edge: EdgeRef) geometry.Segment {
    const map = &view.map;
    return switch (edge.side) {
        .top => .{ .a = .{ .x = edge.from, .y = 0 }, .b = .{ .x = edge.to, .y = 0 } },
        .bottom => .{
            .a = .{ .x = edge.from, .y = map.height },
            .b = .{ .x = edge.to, .y = map.height },
        },
        .left => .{ .a = .{ .x = 0, .y = edge.from }, .b = .{ .x = 0, .y = edge.to } },
        .right => .{
            .a = .{ .x = map.width, .y = edge.from },
            .b = .{ .x = map.width, .y = edge.to },
        },
    };
}

/// The Unit's Base set at `centre`, facing as `named`, else as its Models do, or along the x axis
/// before they stand.
pub fn baseAt(view: *const GameView, unit: ids.UnitId, centre: Point, named: ?Facing) Circle {
    const found = view.findUnit(unit).?;
    const base = base_size.baseOf(content.unitProfile(view.rules_version, found.profile));
    const standing = if (found.models.len > 0) found.models[0].facing else 0;
    return base.at(centre, named orelse standing);
}

/// Whether a Model of the Unit is within `distance` of an Enemy Model.
fn enemyNear(view: *const GameView, unit: ids.UnitId, distance: i32) bool {
    const arrived = view.findUnit(unit).?;
    for (arrived.models) |model| {
        if (baseNearEnemy(view, arrived.owner, reader_file.circleOf(model), distance)) return true;
    }
    return false;
}

/// Whether `circle`, one Base of a Unit of `owner`, is within `distance` of an Enemy Model.
pub fn baseNearEnemy(
    view: *const GameView,
    owner: ids.PlayerId,
    circle: Circle,
    distance: i32,
) bool {
    if (distance <= 0) return false;
    const reach = @min(distance, geometry.limits.distance_query_max);
    for (view.units) |other| {
        if (other.owner == owner or !other.onBattlefield()) continue;
        for (other.models) |enemy| {
            if (geometry.circlesWithin(circle, reader_file.circleOf(enemy), reach)) return true;
        }
    }
    return false;
}

/// The ability is paid for and recorded, then what follows the arrival. `limited` is the ability
/// whose Supply limit the arrival counts against.
fn settle(
    exec: *Exec,
    unit: ids.UnitId,
    via: DeployVia,
    enabled: Enabled,
    limited: Enabled,
) Exec.Error!void {
    const player = exec.view().findUnit(unit).?.owner;
    switch (enabled.owner) {
        .card => |card| try payment.pay(exec, player, &.{card}),
        .unit => {},
    }
    // After `unit_deployed`: until it, a Closed Lists Unit may not be named (ADR-0012).
    try exec.emit(.{ .ability_used = .{
        .owner = enabled.owner,
        .player = player,
        .ability = enabled.ability,
        .unit = unit,
        .targets = &.{},
    } });
    const limit = limited.terms;
    if (limit.supply_per_round_max != null or limit.once_per_round) {
        try recordThrough(exec, unit, via, limited);
    }
    if (enabled.terms.returns_from_unit) {
        var ctx: Ctx = .{
            .exec = exec,
            .reader = exec.reader(),
            .player = player,
            .ability = enabled.ability,
            .resolving_floor = @intCast(exec.state.resolving.len),
        };
        try ctx.returnToReserves(viaUnit(via).?);
    }
    // Veil of Shadows hears the PLACE as it hears one on the battlefield (`place.place`).
    if (enabled.terms.place != null) {
        try notify.fire(exec, .{ .place_resolved = .{ .unit = unit } });
    }
    try entered(exec, unit, via);
    // Once the windows the arrival opened are answered.
    if (enabled.terms.ends_activation) try activation.endAfterAction(exec, unit);
}

fn recordThrough(exec: *Exec, unit: ids.UnitId, via: DeployVia, enabled: Enabled) Exec.Error!void {
    const reader = exec.reader();
    const through = viaUnit(via).?;
    const already = supplyThrough(&reader, through, enabled.ability);
    // A Unit that costs no Supply still uses up the once a Round.
    const total = already + @max(1, supply.poolSupply(&reader, unit));
    try expiry.addEffect(exec, through, .{
        .source = enabled.ability,
        .from_unit = through,
        .kind = .{ .ability_defined = .{ total, 0 } },
        .expires = .end_of_round,
    });
}

/// Where a Faction Indicator Deploy is refused before the board is looked at.
fn indicatorRefusal(
    view: *const GameView,
    player: ids.PlayerId,
    sent: UnitPath,
    token: u16,
) ?Rejection {
    const unit = view.findUnit(sent.unit) orelse return .unit_not_found;
    if (unit.owner != player) return .unit_not_yours;
    const indicator = view.findToken(token) orelse return .target_illegal;
    if (indicator.kind != .faction_indicator or indicator.owner != player) return .target_illegal;
    const leader = baseAt(view, sent.unit, sent.to, sent.facing);
    if (!geometry.inBaseContact(leader, indicator.circle)) return .end_illegal;
    return null;
}

/// The Unit or card whose ability allows the arrival; null for an Entry Edge or an indicator.
fn enablerOwner(via: DeployVia) ?command.AbilityOwner {
    return switch (via) {
        .entry_edge, .faction_indicator => null,
        .table_edge => |edge| edge.enabler,
        .place_from, .entry_unit => |from| from.enabler,
        .place_from_entry_edge => |enabled| enabled.enabler,
    };
}

/// The Unit the arrival is made from or through.
fn viaUnit(via: DeployVia) ?ids.UnitId {
    return switch (via) {
        .place_from, .entry_unit => |from| from.unit,
        .entry_edge, .table_edge, .place_from_entry_edge, .faction_indicator => null,
    };
}
