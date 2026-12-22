//! The moments abilities react to.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const DeployVia = @import("command.zig").DeployVia;
const ActionKind = @import("action.zig").ActionKind;
const Event = @import("event.zig").Event;

pub const TriggerKind = enum {
    unspecified,
    charge_declared,
    attack_declared,
    armour_roll,
    damage_total,
    model_destroyed,
    unit_destroyed,
    unit_deployed,
    hidden_lost,
    round_started,
    round_ending,
    charge_succeeded,
    action_resolved,
    activation_started,
    activation_ending,
    /// After the Activation is over and the next one asked: a passive may start an attack here
    /// (the `activation_ending` notify may not ask anything).
    activation_ended,
    action_started,
    attack_resolved,
    ability_resolved,
    debuff_received,
    supply_reduced,
    charge_rolled,
    evade_roll,
    place_resolved,
    entered_battlefield,
    phase_ending,
    move_ended,
    ability_cost,
};

/// A `TriggerKind` with what happened.
pub const Trigger = union(TriggerKind) {
    unspecified,
    charge_declared: Event.ChargeDeclared,
    attack_declared: Attack,
    armour_roll: Damage,
    damage_total: Damage,
    model_destroyed: ModelDestroyed,
    unit_destroyed: Event.UnitRef,
    unit_deployed: Event.UnitRef,
    hidden_lost: Event.UnitRef,
    round_started: Event.RoundStarted,
    round_ending: Event.RoundStarted,
    charge_succeeded: Event.ChargeDeclared,
    action_resolved: Action,
    activation_started: Event.UnitRef,
    activation_ending: Event.UnitRef,
    activation_ended: Event.UnitRef,
    action_started: Action,
    attack_resolved: AttackResolved,
    ability_resolved: Ability,
    debuff_received: Debuff,
    supply_reduced: SupplyReduced,
    charge_rolled: ChargeRolled,
    evade_roll: Damage,
    place_resolved: Event.UnitRef,
    entered_battlefield: Entered,
    phase_ending: Event.PhaseStarted,
    move_ended: Action,
    ability_cost: Ability,

    /// The Units a Trigger names.
    pub const Named = struct {
        single: [3]?ids.UnitId = .{ null, null, null },
        listed: []const ids.UnitId = &.{},
    };

    pub fn named(trigger: Trigger) Named {
        return switch (trigger) {
            .unspecified, .round_started, .round_ending, .phase_ending => .{},
            .charge_declared, .charge_succeeded => |charge| .{
                .single = .{ charge.unit, null, null },
                .listed = charge.targets,
            },
            .charge_rolled => |charge| .{
                .single = .{ charge.unit, null, null },
                .listed = charge.targets,
            },
            .attack_declared => |attack| two(attack.unit, attack.target),
            .attack_resolved => |attack| two(attack.unit, attack.target),
            .armour_roll, .damage_total, .evade_roll => |damage| two(damage.unit, damage.attacker),
            .model_destroyed => |model| two(model.unit, null),
            .unit_destroyed, .unit_deployed, .hidden_lost => |ref| two(ref.unit, null),
            .activation_started, .activation_ending, .activation_ended, .place_resolved => |ref| {
                return two(ref.unit, null);
            },
            .action_resolved, .action_started, .move_ended => |action| two(action.unit, null),
            .ability_resolved, .ability_cost => |used| two(used.unit, null),
            .debuff_received => |debuff| two(debuff.unit, debuff.from_unit),
            .supply_reduced => |reduced| two(reduced.unit, null),
            .entered_battlefield => |entered| .{
                .single = .{ entered.unit, viaUnit(entered.via), enablerUnit(entered.via) },
            },
        };
    }

    fn two(first: ?ids.UnitId, second: ?ids.UnitId) Named {
        return .{ .single = .{ first, second, null } };
    }

    fn viaUnit(via: DeployVia) ?ids.UnitId {
        return switch (via) {
            .place_from, .entry_unit => |from| from.unit,
            .entry_edge, .table_edge, .place_from_entry_edge, .faction_indicator => null,
        };
    }

    fn enablerUnit(via: DeployVia) ?ids.UnitId {
        const enabler = switch (via) {
            .table_edge => |edge| edge.enabler,
            .place_from, .entry_unit => |from| from.enabler,
            .place_from_entry_edge => |enabled| enabled.enabler,
            .entry_edge, .faction_indicator => return null,
        };
        return enabler.unitOrNull();
    }

    /// One per target of a Batch, the primary target's first.
    pub const AttackResolved = struct {
        unit: ids.UnitId,
        weapon: data.WeaponId,
        target: ids.UnitId,
        damage_dealt: u16,
        supply_reduced: u8,
        destroyed: bool,
    };

    pub const SupplyReduced = struct {
        unit: ids.UnitId,
        owner: ids.PlayerId,
        amount: u8,
        /// The Unit had INFESTATION before the removal (a Destroyed Unit's Statuses end first).
        was_infested: bool = false,
        /// The Unit's Models as they stood before the removal: a Destroyed Unit has none left
        /// to measure to.
        stood: []const geometry.Circle,

        /// A Destroyed infested 0-Supply token reduces nothing: only Stukov's listeners hear it.
        pub fn lost(self: SupplyReduced) bool {
            return self.amount > 0;
        }
    };

    /// An ability, as it resolves or is priced.
    pub const Ability = struct {
        player: ids.PlayerId,
        /// The acting Unit.
        unit: ?ids.UnitId,
        ability: data.AbilityId,
        from_card: bool,
    };

    pub const Debuff = struct {
        unit: ids.UnitId,
        source: data.AbilityId,
        from_unit: ?ids.UnitId,
    };

    pub const ChargeRolled = struct {
        unit: ids.UnitId,
        targets: []const ids.UnitId,
        results: []const Event.DieFace,
    };

    pub const Entered = struct {
        unit: ids.UnitId,
        via: DeployVia,
    };

    /// A removed Model has no index any more: later ones move down. This is where it stood.
    pub const ModelDestroyed = struct {
        unit: ids.UnitId,
        position: geometry.Point,
        /// How many of the Unit's Models one removal took (Detonation: "each Model").
        together: u8 = 1,
    };

    /// `attack_declared` comes once per target of a Batch, the primary target's first.
    pub const Attack = struct {
        unit: ids.UnitId,
        /// The weapon's id, not a slot: a Model removed in an earlier window moves slots.
        weapon: data.WeaponId,
        target: ids.UnitId,
        /// `attack_declared`: the Units a Reaction could redirect it to.
        redirectable: []const ids.UnitId = &.{},
    };

    pub const Damage = struct {
        /// The Unit being hurt.
        unit: ids.UnitId,
        attacker: ?ids.UnitId,
        amount: u16,
    };

    pub const Action = struct {
        unit: ids.UnitId,
        action: ActionKind,
        /// `move_ended`: the Leading Model; null where no move names one.
        leader: ?ids.ModelIndex = null,
    };
};
