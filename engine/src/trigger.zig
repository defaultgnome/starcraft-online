//! The moments abilities react to.

const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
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

    /// A removed Model has no index any more: later ones move down. This is where it stood.
    pub const ModelDestroyed = struct {
        unit: ids.UnitId,
        position: geometry.Point,
    };

    pub const Attack = struct {
        unit: ids.UnitId,
        weapon: u8,
        target: ids.UnitId,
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
    };
};
