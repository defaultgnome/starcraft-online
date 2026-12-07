//! Whether a game can be played from a Setup. A Setup is built from what players sent and from
//! stored rows, so a bad one is an error, not an assert.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const content = @import("content.zig");
const geometry = @import("geometry.zig");
const lists = @import("lists.zig");
const ids = @import("ids.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Setup = @import("setup.zig").Setup;

pub const SetupError = Allocator.Error || Battlefield.ValidateError || error{
    ListIllegal,
    /// One player brought the same card twice to the Draft (rules 9.2).
    CardRepeated,
    PlayerOutOfRange,
    /// The map is not the size a Deployment Card prints.
    MapSizeMismatch,
    MarkerOnImpassable,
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
}

fn checkDeployment(
    map: *const Battlefield,
    rules_version: RulesVersion,
    id: data.DeploymentCardId,
) SetupError!void {
    const card = content.deploymentCard(rules_version, id);
    const width = @as(i32, card.battlefield_width_inches) * 100;
    const height = @as(i32, card.battlefield_height_inches) * 100;
    if (map.width != width) return error.MapSizeMismatch;
    if (map.height != height) return error.MapSizeMismatch;
    for (card.mission_markers) |printed| {
        const marker: geometry.Circle = .{
            .centre = .{
                .x = @as(i32, printed.x_inches) * 100,
                .y = @as(i32, printed.y_inches) * 100,
            },
            .radius = geometry.limits.marker_radius,
        };
        // R-074
        for (map.terrain) |piece| {
            if (!geometry.isImpassable(piece)) continue;
            if (geometry.polygon.circleOverlaps(piece.footprint, marker)) {
                return error.MarkerOnImpassable;
            }
        }
    }
}

fn checkLists(arena: Allocator, setup: *const Setup, rules_version: RulesVersion) SetupError!void {
    // ponytail: every card in the data is for one Engagement Scale, so any of them tells it.
    const deployment = switch (setup.cards) {
        .fixed => |fixed| fixed.deployment,
        .draft => |draft| draft.deployments[0][0],
    };
    const settings: lists.TableSettings = .{
        .engagement_scale = content.deploymentCard(rules_version, deployment).engagement_scale,
        .minerals_max = setup.minerals_max,
    };
    for (setup.players) |player| {
        const report = try lists.validate(arena, player.list, rules_version, settings);
        if (report.violations.len > 0) return error.ListIllegal;
    }
}
