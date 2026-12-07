//! Schema of one Mission Card (rules 5.5): Engagement Scale, Supply Pool, Game Length and the
//! printed conditions. Each `cards/mission/<card>.zon` file is typed by `MissionCard`. The
//! numbers the engine needs are fields; the condition texts are what players read, and their
//! scoring behaviour will be engine code, as abilities are (ADR-0001).

const EngagementScale = @import("engagement_scale.zig").EngagementScale;

pub const MissionCardId = @import("mission_card_id.zig").MissionCardId;

pub const MissionCard = struct {
    id: MissionCardId,
    name: []const u8,
    engagement_scale: EngagementScale,
    /// Rounds played before the game ends.
    game_length_rounds: u8,
    /// Each player's Supply Pool in Round 1.
    starting_supply: u8,
    /// Added to the Supply Pool at the start of each later Round.
    supply_escalation: u8,
    /// The side every Mission Marker starts on.
    mission_markers_start: MissionMarkerState,
    /// The game ends at once when a player leads by at least this many VP.
    instant_win_lead_vp: ?u8 = null,
    parameters_text: []const u8,
    scoring_text: []const u8,
    additional_text: []const u8 = "",

    pub const MissionMarkerState = enum { activated, deactivated };
};
