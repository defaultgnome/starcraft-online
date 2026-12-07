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

    /// The Units a Trigger names.
    pub const Named = struct {
        single: [2]?ids.UnitId = .{ null, null },
        listed: []const ids.UnitId = &.{},
    };

    pub fn named(trigger: Trigger) Named {
        return switch (trigger) {
            .unspecified, .round_started, .round_ending => .{},
            .charge_declared, .charge_succeeded => |charge| .{
                .single = .{ charge.unit, null },
                .listed = charge.targets,
            },
            .attack_declared => |attack| .{ .single = .{ attack.unit, attack.target } },
            .armour_roll, .damage_total => |damage| .{
                .single = .{ damage.unit, damage.attacker },
            },
            .model_destroyed => |model| .{ .single = .{ model.unit, null } },
            .unit_destroyed, .unit_deployed, .hidden_lost => |ref| .{
                .single = .{ ref.unit, null },
            },
            .action_resolved => |action| .{ .single = .{ action.unit, null } },
        };
    }

    /// A removed Model has no index any more: later ones move down. This is where it stood.
    pub const ModelDestroyed = struct {
        unit: ids.UnitId,
        position: geometry.Point,
    };

    pub const Attack = struct {
        unit: ids.UnitId,
        /// The printed name, not a slot: a Model removed in an earlier window moves slots.
        weapon: []const u8,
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
