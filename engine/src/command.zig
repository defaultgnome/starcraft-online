//! What a player asks the engine to do. The server attaches who sent it; the command itself
//! never names its player, so a client cannot act for the other seat. Append-only, like events.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const Event = @import("event.zig").Event;
const CardIndex = @import("player.zig").CardIndex;

/// What an ability is aimed at.
pub const Target = union(enum) {
    unit: ids.UnitId,
    model: Event.ModelRef,
    point: geometry.Point,
    marker: u8,
};

/// Whose card prints the ability being used.
pub const AbilityOwner = union(enum) {
    unit: ids.UnitId,
    card: CardIndex,
};

/// The Leading Model's move, with optional hand placement of the others.
pub const LeaderPath = struct {
    leader: ids.ModelIndex = 0,
    to: geometry.Point,
    waypoints: []const geometry.Point = &.{},
    /// By follower order; empty places them automatically (R-001).
    followers: []const geometry.Point = &.{},
};

pub const Command = union(enum) {
    deploy: UnitPath,
    move: UnitPath,
    disengage: UnitPath,
    hold: UnitOnly,
    run: UnitPath,
    ranged_attack: Attack,
    /// Retired: a Charge is `declare_charge` then `charge_move`.
    charge: Charge,
    /// Retired: Close Ranks is part of `close_combat_attack`.
    close_ranks: UnitOnly,
    close_combat_attack: Attack,
    pass,
    react: React,
    decline_reaction,
    choose: Pick,
    draft_pick: Pick,
    /// Logged by the room when the decision clock runs out; resolves to the decision's default.
    timeout,
    use_ability: UseAbility,
    declare_charge: DeclareCharge,
    charge_move: ChargeMove,
    end_activation,
    remove_casualties: RemoveCasualties,
    mission_action: MissionAction,
    /// Either player, at any time.
    concede,

    pub const UnitOnly = struct {
        unit: ids.UnitId,
    };

    /// The Leading Model's endpoint, optionally routed through waypoints.
    pub const UnitPath = struct {
        unit: ids.UnitId,
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
        leader: ids.ModelIndex = 0,
        /// Deploy only: where the path starts, outside the Entry Edge.
        from: ?geometry.Point = null,
        /// By follower order; empty places them automatically (R-001).
        followers: []const geometry.Point = &.{},
    };

    pub const Attack = struct {
        unit: ids.UnitId,
        target: ids.UnitId,
        /// A slot of the Unit's loadout: the card's weapons, then those upgrades bring.
        weapon: u8,
        spotter: ?Event.ModelRef = null,
        /// Close combat only: a move made before attacking.
        close_ranks: ?LeaderPath = null,
        /// Close combat only: preference for Models that could hit several Units (R-064).
        targets: []const ids.UnitId = &.{},
    };

    pub const Charge = struct {
        unit: ids.UnitId,
        target: ids.UnitId,
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
    };

    pub const React = struct {
        unit: ids.UnitId,
        ability: data.AbilityId,
        targets: []const Target = &.{},
        payment: []const CardIndex = &.{},
    };

    pub const Pick = struct {
        option: u8,
    };

    pub const UseAbility = struct {
        /// The acting Unit.
        unit: ids.UnitId,
        owner: AbilityOwner,
        ability: data.AbilityId,
        targets: []const Target,
        /// Cards exhausted to pay the cost.
        payment: []const CardIndex,
    };

    pub const DeclareCharge = struct {
        unit: ids.UnitId,
        targets: []const ids.UnitId,
        leader: ids.ModelIndex = 0,
    };

    pub const ChargeMove = struct {
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
        followers: []const geometry.Point = &.{},
    };

    pub const RemoveCasualties = struct {
        /// In removal order.
        models: []const ids.ModelIndex,
    };

    pub const MissionAction = struct {
        unit: ids.UnitId,
        marker: u8,
        kind: Kind,

        pub const Kind = enum { sabotage_up, sabotage_down, gather };
    };
};
