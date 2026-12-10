//! A unit in play: which card it is, who owns it and where its models stand.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const effect = @import("effect.zig");
const Phase = @import("phase.zig").Phase;

pub const Unit = struct {
    id: ids.UnitId,
    owner: ids.PlayerId,
    profile: data.UnitProfileId,
    /// False while the unit waits in Reserves.
    deployed: bool,
    models: []const Model,
    /// Those still held, in list order: a Specialist upgrade leaves with its Model.
    upgrades: []const data.UpgradeId = &.{},
    /// The Damage Marker: damage the Unit carries (rules 8.7.4).
    damage: u16 = 0,
    destroyed: bool = false,
    /// The Phase of this Round's Activation Marker.
    activated_in: ?Phase = null,
    statuses: effect.Statuses = .{},
    /// Those of `statuses` held besides an Effect's grant: the grant ending leaves them.
    statuses_own: effect.Statuses = .{},
    effects: []const effect.Effect = &.{},
    /// Once Per Round (10.2, 10.4).
    used_round: []const data.AbilityId = &.{},
    /// Once per Game.
    used_game: []const data.AbilityId = &.{},
    /// The result of the last repositioning (4.4).
    in_coherency: bool = true,
    /// No Ranged Attack or Charge this Round (8.5.4).
    disengage_penalty: bool = false,
    /// The Mission Marker it has claimed.
    carrying_marker: ?u8 = null,
    /// The Composition Option's Models. A Unit that never deployed has no `models` yet.
    model_count_starting: u8 = 0,
    /// Its first Model, the one a Shield belongs to, has been removed.
    first_model_removed: bool = false,
    /// The weapons used since the last Activation Marker (R-082).
    weapons_fired: []const data.WeaponId = &.{},
    /// The Round it last Deployed in; 0 for never.
    deployed_round: u8 = 0,
    /// The Parent of a Summoned Unit; its own id for one with no parent (R-127).
    summoned_by: ?ids.UnitId = null,
    /// Made by MORPH: new to the game like a Summoned Unit, yet it scores as any other (FAQ).
    morphed: bool = false,
    /// Closed Lists: shown to the opponent while still in Reserves, by using an ability there
    /// (FAQ Raiders Roll, ADR-0012).
    revealed: bool = false,

    /// The Models it has, or would deploy with; 0 once destroyed.
    pub fn modelCount(unit: *const Unit) u8 {
        if (unit.destroyed) return 0;
        if (unit.models.len == 0 and !unit.deployed) return unit.model_count_starting;
        return @intCast(@min(unit.models.len, std.math.maxInt(u8)));
    }

    /// Deployed, not destroyed, and with at least one Model.
    pub fn onBattlefield(unit: *const Unit) bool {
        return unit.deployed and !unit.destroyed and unit.models.len > 0;
    }
};

pub const Model = struct {
    position: geometry.Point,
    base: geometry.Base,
    /// Which way the Base points (R-192); only an oval or a cross shows it.
    facing: geometry.Facing = 0,
    /// Never written: Damage is carried by the Unit (`Unit.damage`).
    damage: u8,
};
