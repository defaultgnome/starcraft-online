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
const close_combat = @import("actions/close_combat.zig");
const chargeRefusal = @import("rules/charge_eligibility.zig").chargeRefusal;

pub const Error = moving.Error;
pub const DeployCheck = deploying.DeployCheck;
pub const checkDeploy = deploying.checkDeploy;
pub const DeployWay = deploying.DeployWay;
pub const deployWays = deploying.deployWays;
pub const FreeEdge = deploying.FreeEdge;
pub const freeEdges = deploying.freeEdges;
const deploy_reach = @import("query/deploy_reach.zig");
pub const DeployReach = deploy_reach.DeployReach;
pub const Deploying = deploy_reach.Deploying;
pub const deployReach = deploy_reach.deployReach;
pub const CasualtyChoices = casualty.CasualtyChoices;
pub const casualtyChoices = casualty.casualtyChoices;
pub const Move = moving.Move;
pub const MoveCheck = moving.MoveCheck;
pub const checkMove = moving.checkMove;
pub const placeFollowers = moving.placeFollowers;
pub const FollowersCheck = moving.FollowersCheck;
pub const checkFollowers = moving.checkFollowers;
pub const previewMove = @import("query/preview.zig").previewMove;
pub const autoCoherency = @import("query/preview.zig").autoCoherency;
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
pub const abilityTargets = abilities.abilityTargets;
pub const abilityDue = abilities.abilityDue;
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
    // A Unit in Reserves only Deploys.
    if (!unit.onBattlefield()) {
        return action.unitActionsInPhase(view.phase, unit.deployed, penalised);
    }
    // Part 11, SIEGE MODE: no Move, Disengage or Run; `chargeRefusal` answers for the Charge.
    const mobile = !unit.statuses.siege_mode;
    return switch (view.phase) {
        .movement => listed(.{
            .move = mobile,
            .disengage = mobile and reader.engaged(unit_id),
        }),
        // A Disengage takes Ranged Attack and Charge for the Round (rules 8.5.4).
        .assault => listed(.{
            .run = mobile,
            .ranged_attack = !penalised and reader.loadout(unit_id).armed(.assault),
            .charge = !penalised and chargeRefusal(reader, unit_id) == null,
            .mission = mission_action.offered(reader, unit_id),
        }),
        // Part 11, SIEGE MODE: no Close Ranks; nor with every Model in Base contact (FAQ).
        .combat => if (mobile and close_combat.hasUnpinned(reader.loadBoard(), unit_id))
            &.{ .close_combat_attack, .close_ranks }
        else
            &.{.close_combat_attack},
        .scoring => action.actionsInPhase(view.phase),
    };
}

/// What a Unit on the battlefield is offered in the Movement or Assault Phase; Hold always is.
const Offers = struct {
    move: bool = false,
    disengage: bool = false,
    run: bool = false,
    ranged_attack: bool = false,
    charge: bool = false,
    mission: ?action.ActionKind = null,
};

/// The list `offers` names. Every list is comptime: `legalActions` has nowhere to put one.
fn listed(offers: Offers) []const action.ActionKind {
    if (offers.mission) |kind| assert(kind == .gather or kind == .sabotage);
    const flags = [_]bool{
        offers.move,
        offers.disengage,
        offers.run,
        offers.ranged_attack,
        offers.charge,
        offers.mission == .gather,
        offers.mission == .sabotage,
    };
    var bits: u7 = 0;
    for (flags, 0..) |on, index| bits |= @as(u7, @intFromBool(on)) << @intCast(index);
    @setEvalBranchQuota(20_000);
    return switch (bits) {
        inline else => |chosen| comptime listOf(chosen),
    };
}

/// `bits` in the order of `listed`'s flags.
fn listOf(comptime bits: u7) []const action.ActionKind {
    const kinds = [_]action.ActionKind{
        .move, .disengage, .run, .ranged_attack, .charge, .gather, .sabotage,
    };
    var list: []const action.ActionKind = &.{};
    for (kinds, 0..) |kind, index| {
        // Hold sits before the Ranged Attack.
        if (kind == .ranged_attack) list = list ++ .{.hold};
        if (bits & (1 << index) != 0) list = list ++ .{kind};
    }
    return list;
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
