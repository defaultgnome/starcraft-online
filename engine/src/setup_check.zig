//! Whether a game can be played from a Setup. A Setup is built from what players sent and from
//! stored rows, so a bad one is an error, not an assert.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const content = @import("content.zig");
const geometry = @import("geometry.zig");
const lists = @import("lists.zig");
const marker_file = @import("marker.zig");
const setup_build = @import("setup_build.zig");
const ids = @import("ids.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Setup = @import("setup.zig").Setup;

pub const SetupError = setup_build.BuildError || Battlefield.ValidateError || error{
    ListIllegal,
    /// One player brought the same card twice to the Draft (rules 9.2).
    CardRepeated,
    PlayerOutOfRange,
    /// The map is not the size a Deployment Card prints.
    MapSizeMismatch,
    MarkerOnImpassable,
    /// At a Custom table, a Mission Card is not for the scale of the map.
    MissionCardWrongScale,
    /// The armies have more Models than a battlefield holds.
    TooManyModels,
    /// `Setup.units` are not the ones `setup_build.fromLists` makes of the lists.
    UnitsNotFromLists,
    /// In a Draft, a list names Mission or Deployment Cards other than the seat's.
    DraftCardsNotFromLists,
};

/// Every Deployment Card the game may end up with must fit the map.
pub fn check(arena: Allocator, setup: *const Setup, rules_version: RulesVersion) SetupError!void {
    try setup.map.validate();
    switch (setup.cards) {
        .fixed => |*fixed| {
            if (fixed.red >= ids.player_count) return error.PlayerOutOfRange;
            try checkDeployment(&setup.map, rules_version, fixed.deployment);
        },
        .draft => |*draft| {
            for (draft.missions, draft.deployments) |missions, deployments| {
                if (missions[0] == missions[1]) return error.CardRepeated;
                if (deployments[0] == deployments[1]) return error.CardRepeated;
                for (deployments) |id| try checkDeployment(&setup.map, rules_version, id);
            }
        },
    }
    try checkLists(arena, setup, rules_version);
    try checkModelCount(setup);
    try checkUnits(arena, setup);
}

fn checkDeployment(
    map: *const Battlefield,
    rules_version: RulesVersion,
    id: data.DeploymentCardId,
) SetupError!void {
    const card = content.deploymentCard(rules_version, id);
    const width = @as(i32, card.battlefield_width_inches) * geometry.limits.units_per_inch;
    const height = @as(i32, card.battlefield_height_inches) * geometry.limits.units_per_inch;
    if (map.width != width) return error.MapSizeMismatch;
    if (map.height != height) return error.MapSizeMismatch;
    for (card.mission_markers) |printed| {
        const position = printed orelse continue;
        const marker: geometry.Circle = .{
            .centre = marker_file.printedPosition(position),
            .radius = geometry.limits.marker_radius,
        };
        // R-074
        for (map.terrain, 0..) |piece, index| {
            if (!geometry.isImpassable(map.terrain, @intCast(index))) continue;
            if (geometry.polygon.circleOverlaps(piece.footprint, marker)) {
                return error.MarkerOnImpassable;
            }
        }
    }
}

fn checkLists(arena: Allocator, setup: *const Setup, rules_version: RulesVersion) SetupError!void {
    // Every card in the data is for one Engagement Scale, so any of them tells it.
    const deployment = switch (setup.cards) {
        .fixed => |fixed| fixed.deployment,
        .draft => |draft| draft.deployments[0][0],
    };
    // R-011: at a Custom table the map, which `check` has matched to the Deployment Cards, sets
    // the scale.
    const scale = content.deploymentCard(rules_version, deployment).engagement_scale;
    if (setup.minerals_max != null) {
        switch (setup.cards) {
            .fixed => |*fixed| try checkMissionScale(rules_version, scale, &.{fixed.mission}),
            .draft => |*draft| for (draft.missions) |missions| {
                try checkMissionScale(rules_version, scale, &missions);
            },
        }
    }
    const settings: lists.TableSettings = if (setup.minerals_max) |minerals_max| .{ .custom = .{
        .minerals_max = minerals_max,
        .gas_max = setup.gas_max orelse
            @intCast(@as(u32, minerals_max) * data.engagement_scale.gas_percent / 100),
    } } else .{ .scale = scale };
    for (setup.players, 0..) |player, seat| {
        const report = try lists.validate(arena, player.list, rules_version, settings);
        // The game's cards are `Setup.cards`, which `check` already checks.
        for (report.violations) |violation| {
            if (!violation.rule.isDraftCard()) return error.ListIllegal;
        }
        try checkDraftCards(setup, player.list, seat);
    }
}

fn checkMissionScale(
    rules_version: RulesVersion,
    scale: data.EngagementScale,
    missions: []const data.MissionCardId,
) SetupError!void {
    for (missions) |id| {
        if (content.missionCard(rules_version, id).engagement_scale != scale) {
            return error.MissionCardWrongScale;
        }
    }
}

/// In a Draft, the cards a list names are the cards its player brings. A list that names none
/// (a Setup stored before lists held them) is not compared.
fn checkDraftCards(setup: *const Setup, list: lists.List, seat: usize) SetupError!void {
    const draft = switch (setup.cards) {
        .draft => |draft| draft,
        .fixed => return,
    };
    if (list.mission_cards.len > 0 and !sameCards(list.mission_cards, &draft.missions[seat])) {
        return error.DraftCardsNotFromLists;
    }
    if (list.deployment_cards.len > 0 and
        !sameCards(list.deployment_cards, &draft.deployments[seat]))
    {
        return error.DraftCardsNotFromLists;
    }
}

/// Whether `listed` holds the same cards as `brought`, in any order.
fn sameCards(listed: anytype, brought: anytype) bool {
    if (listed.len != brought.len) return false;
    for (brought) |card| {
        if (std.mem.indexOfScalar(@TypeOf(card), listed, card) == null) return false;
    }
    return true;
}

/// So that no Deploy can ever find the battlefield full. Call after `checkLists`, which bounds
/// the number of Units.
fn checkModelCount(setup: *const Setup) SetupError!void {
    var model_count: u32 = 0;
    for (setup.players) |player| {
        for (player.list.units) |listed| model_count += listed.models;
    }
    if (model_count > geometry.limits.board_model_count_max) return error.TooManyModels;
}

/// A stored or hand-edited Unit must not get past the list rules.
fn checkUnits(arena: Allocator, setup: *const Setup) SetupError!void {
    const armies = .{ setup.players[0].list, setup.players[1].list };
    const built = try setup_build.fromLists(arena, setup.map, armies, setup.cards, setup.roster);
    // As text, so that every field a Unit has or gains is compared.
    const wanted = try std.json.Stringify.valueAlloc(arena, built.units, .{});
    const given = try std.json.Stringify.valueAlloc(arena, setup.units, .{});
    if (!std.mem.eql(u8, wanted, given)) return error.UnitsNotFromLists;
}
