//! Read-only questions about a view, shared by the browser (wasm) and the server.

const std = @import("std");
const assert = std.debug.assert;
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const action = @import("action.zig");
const eligibility = @import("query/eligibility.zig");
const mission_action = @import("actions/mission_action.zig");
const Decision = @import("decision.zig").Decision;
const GameView = @import("game_view.zig").GameView;
const Phase = @import("phase.zig").Phase;
const Unit = @import("unit.zig").Unit;
const abilities = @import("query/abilities.zig");
const hash = @import("query/hash.zig");
const scene = @import("query/scene.zig");
const Scratch = @import("query/Scratch.zig");
const markers = @import("query/markers.zig");
const deploying = @import("query/deploy.zig");
const moving = @import("query/movement.zig");
const shading = @import("query/shading.zig");
const supply = @import("query/supply.zig");
const targets = @import("query/targets.zig");
const units = @import("query/units.zig");
const blast = @import("query/blast.zig");
const casualty = @import("query/casualties.zig");
const Reader = @import("abilities/reader.zig").Reader;
const disengagePenalty = @import("rules/penalty.zig").disengagePenalty;
const chargeRefusal = @import("rules/charge_eligibility.zig").chargeRefusal;

pub const Error = moving.Error;
pub const DeployCheck = deploying.DeployCheck;
pub const checkDeploy = deploying.checkDeploy;
pub const DeployWay = deploying.DeployWay;
pub const deployWays = deploying.deployWays;
pub const FreeEdge = deploying.FreeEdge;
pub const freeEdges = deploying.freeEdges;
pub const CasualtyChoices = casualty.CasualtyChoices;
pub const casualtyChoices = casualty.casualtyChoices;
pub const Move = moving.Move;
pub const MoveCheck = moving.MoveCheck;
pub const checkMove = moving.checkMove;
pub const placeFollowers = moving.placeFollowers;
pub const FollowersCheck = moving.FollowersCheck;
pub const checkFollowers = moving.checkFollowers;
pub const Follower = @import("geometry/place_followers.zig").Spot;
pub const Reach = shading.Reach;
pub const Shading = shading.Shading;
pub const moveReach = shading.moveReach;
pub const followerReach = shading.followerReach;
pub const PointAim = shading.PointAim;
pub const pointTargets = shading.pointTargets;
pub const Measure = units.Measure;
pub const measure = units.measure;
pub const visibleModels = units.visibleModels;
pub const TargetOption = targets.TargetOption;
pub const validTargets = targets.validTargets;
pub const BlastCover = blast.BlastCover;
pub const CoveredUnit = blast.CoveredUnit;
pub const blastCover = blast.blastCover;
pub const UnitWeapon = targets.UnitWeapon;
pub const unitWeapons = targets.unitWeapons;
pub const chargeTargets = targets.chargeTargets;
pub const ChargeOption = targets.ChargeOption;
pub const chargeOptions = targets.chargeOptions;
/// What a token of a kind is set as; null while the data gives it no size.
pub const tokenBase = @import("abilities/tokens.zig").base;
pub const AbilityOption = abilities.AbilityOption;
pub const usableAbilities = abilities.usableAbilities;
pub const usableAbilitiesOf = abilities.usableAbilitiesOf;
pub const eligibleReactions = abilities.eligibleReactions;
pub const triggerNamed = abilities.namedOf;
pub const Control = markers.Control;
pub const markerControl = markers.markerControl;
pub const availableSupply = supply.availableSupply;
pub const SupplyReport = supply.SupplyReport;
pub const supplyReport = supply.supplyReport;
pub const hashView = hash.hashView;

/// Actions `unit_id` may take now: none unless its owner is the one activating it. The view must
/// load as a board.
pub fn legalActions(view: *const GameView, unit_id: ids.UnitId) []const action.ActionKind {
    // There is no allocator to take: the Board is built on the stack.
    var buffer: [scene.board_bytes_max]u8 align(@alignOf(geometry.Body)) = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    var scratch: Scratch = .{ .arena = fixed.allocator() };
    const reader: Reader = .{ .view = view, .scratch = &scratch };
    const actions = legalActionsOf(&reader, unit_id);
    // The buffer holds the fullest Board that loads.
    assert(scratch.failure == null);
    return actions;
}

/// `legalActions` for a caller that has a Reader with a `scratch`, whose Board is then reused.
pub fn legalActionsOf(reader: *const Reader, unit_id: ids.UnitId) []const action.ActionKind {
    const view = reader.view;
    const unit = view.findUnit(unit_id) orelse return &.{};
    const top = view.decisionTop() orelse return &.{};
    if (unit.destroyed or top.player() != unit.owner) return &.{};
    const penalised = disengagePenalty(reader, unit_id);
    switch (top) {
        .activation => if (!eligibility.unitMayActivate(reader, unit_id)) return &.{},
        .unit_turn => |turn| {
            if (turn.unit != unit_id) return &.{};
            switch (turn.stage) {
                .before_action => {},
                // Only a Ranged Attack takes several commands.
                .in_action => return batchActions(view.phase, penalised),
                .after_action => return &.{},
            }
        },
        .reaction_window, .choice, .draft_pick, .charge_move, .casualties => return &.{},
        .ability_input, .displacement => return &.{},
    }
    const offered = action.unitActionsInPhase(view.phase, unit.deployed, penalised);
    if (view.phase != .assault or !unit.onBattlefield()) return offered;
    // Charge is offered only to a Unit the declaration takes (not Flying, BURROWED or Engaged).
    const charges = !penalised and chargeRefusal(reader, unit_id) == null;
    return assaultActions(penalised, charges, mission_action.offered(reader, unit_id));
}

/// `unitActionsInPhase` in the Assault Phase, less a Charge the Unit may not declare, and the
/// Mission Action.
fn assaultActions(
    disengage_penalty: bool,
    charges: bool,
    extra: ?action.ActionKind,
) []const action.ActionKind {
    // A Disengage takes Ranged Attack and Charge for the Round (rules 8.5.4).
    if (disengage_penalty) return switch (extra orelse return &.{ .run, .hold }) {
        .gather => &.{ .run, .hold, .gather },
        .sabotage => &.{ .run, .hold, .sabotage },
        else => unreachable,
    };
    if (!charges) return switch (extra orelse return &.{ .run, .hold, .ranged_attack }) {
        .gather => &.{ .run, .hold, .ranged_attack, .gather },
        .sabotage => &.{ .run, .hold, .ranged_attack, .sabotage },
        else => unreachable,
    };
    return switch (extra orelse return action.actionsInPhase(.assault)) {
        .gather => &.{ .run, .hold, .ranged_attack, .charge, .gather },
        .sabotage => &.{ .run, .hold, .ranged_attack, .charge, .sabotage },
        else => unreachable,
    };
}

fn batchActions(phase: Phase, disengage_penalty: bool) []const action.ActionKind {
    if (phase != .assault or disengage_penalty) return &.{};
    return &.{.ranged_attack};
}

test "legalActions follows the Unit Turn, its stage and the Disengage penalty" {
    var roster = [_]Unit{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        .{ .id = 2, .owner = 1, .profile = .marauder, .deployed = false, .models = &.{} },
    };
    var turn = [_]Decision{.{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } }};
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &roster,
        .decisions = &turn,
    };
    try expectActions(&.{ .run, .hold, .ranged_attack, .charge }, &view, 1);
    try expectActions(&.{}, &view, 2);
    try expectActions(&.{}, &view, 99);
    roster[0].disengage_penalty = true;
    try expectActions(&.{ .run, .hold }, &view, 1);
    turn[0].unit_turn.stage = .in_action;
    try expectActions(&.{}, &view, 1);
    roster[0].disengage_penalty = false;
    try expectActions(&.{.ranged_attack}, &view, 1);
    turn[0].unit_turn.stage = .after_action;
    try expectActions(&.{}, &view, 1);
    turn[0] = .{ .activation = .{ .player = 1 } };
    try expectActions(&.{}, &view, 1);
}

fn expectActions(
    expected: []const action.ActionKind,
    view: *const GameView,
    unit: ids.UnitId,
) !void {
    try std.testing.expectEqualSlices(action.ActionKind, expected, legalActions(view, unit));
}
