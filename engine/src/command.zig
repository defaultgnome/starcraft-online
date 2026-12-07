//! What a player asks the engine to do. The server attaches who sent it; the command itself
//! never names its player, so a client cannot act for the other seat.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");

pub const Command = union(enum) {
    deploy: UnitPath,
    move: UnitPath,
    disengage: UnitPath,
    hold: UnitOnly,
    run: UnitPath,
    ranged_attack: Attack,
    charge: Charge,
    close_ranks: UnitOnly,
    close_combat_attack: Attack,
    pass,
    react: React,
    decline_reaction,
    choose: Pick,
    draft_pick: Pick,
    /// Logged by the room when the decision clock runs out; resolves to the decision's default.
    timeout,

    pub const UnitOnly = struct {
        unit: ids.UnitId,
    };

    /// The Leading Model's endpoint, optionally routed through waypoints.
    pub const UnitPath = struct {
        unit: ids.UnitId,
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
    };

    pub const Attack = struct {
        unit: ids.UnitId,
        target: ids.UnitId,
        /// Index into the unit profile's `weapons`.
        weapon: u8,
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
    };

    pub const Pick = struct {
        option: u8,
    };
};
