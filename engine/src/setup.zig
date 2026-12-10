//! What a game starts from: the agreed map, both players' lists and their units, all in
//! Reserves. Stored with each game, so append-only: new fields have defaults.

const data = @import("data");
const ids = @import("ids.zig");
const lists = @import("lists.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const GameView = @import("game_view.zig").GameView;
const Unit = @import("unit.zig").Unit;

pub const Setup = struct {
    map: Battlefield,
    /// Built from the lists.
    units: []const Unit,
    players: [ids.player_count]SetupPlayer = .{
        .{ .list = .{ .faction_card = .terran_armed_forces } },
        .{ .list = .{ .faction_card = .zerg_swarm } },
    },
    cards: CardChoice = .{
        .fixed = .{ .mission = .frontlines, .deployment = .meeting_engagement, .red = 0 },
    },
    roster: GameView.Roster = .open,
    /// With `minerals_max`, a Custom table's limits. Null gas with a set Mineral limit: a Setup
    /// stored before Custom; gas is the scales' share (`gas_percent`).
    minerals_max: ?u16 = null,
    gas_max: ?u16 = null,

    pub const SetupPlayer = struct {
        list: lists.List,
    };

    pub const CardChoice = union(enum) {
        fixed: Fixed,
        draft: Draft,
    };

    pub const Fixed = struct {
        mission: data.MissionCardId,
        deployment: data.DeploymentCardId,
        red: ids.PlayerId,
    };

    /// Each player brings 2 Mission and 2 Deployment Cards (rules 9.2), indexed by seat.
    pub const Draft = struct {
        missions: [ids.player_count][2]data.MissionCardId,
        deployments: [ids.player_count][2]data.DeploymentCardId,
    };
};
