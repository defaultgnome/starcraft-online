//! Schema of one Deployment Card (rules 5.6, 9.2.1): Engagement Scale, battlefield size, each
//! Colour's Entry Edges and the Mission Marker positions. Each
//! `cards/deployment/<card>.zon` file is typed by `DeploymentCard`. Positions are whole inches
//! from the battlefield's top-left corner, x to the right and y down, as the cards print them.

const EngagementScale = @import("engagement_scale.zig").EngagementScale;
const PlayerColour = @import("player_colour.zig").PlayerColour;

pub const DeploymentCardId = @import("deployment_card_id.zig").DeploymentCardId;

pub const DeploymentCard = struct {
    id: DeploymentCardId,
    name: []const u8,
    engagement_scale: EngagementScale,
    battlefield_width_inches: u8,
    battlefield_height_inches: u8,
    /// Depth of the Zone of Influence in from each Entry Edge.
    zone_of_influence_depth_inches: u8 = 6,
    entry_edges: []const EntryEdge,
    /// Index 0 is Mission Marker 1. Null where the card has no such marker: Skirmish cards
    /// have only Markers 1, 2 and 5.
    mission_markers: [mission_marker_count]?Position,

    pub const mission_marker_count = 5;

    /// A stretch of one table edge a Colour deploys from.
    pub const EntryEdge = struct {
        colour: PlayerColour,
        side: Side,
        /// Along the edge: x for top and bottom, y for left and right. `from` < `to`.
        from_inches: u8,
        to_inches: u8,
    };

    pub const Side = enum { top, bottom, left, right };

    pub const Position = struct {
        x_inches: u8,
        y_inches: u8,
    };
};
