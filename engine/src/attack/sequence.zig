//! The attack sequence from Attack Pool to Total Damage (rules 8.7.4).

const data = @import("data");
const ids = @import("../ids.zig");
const casualties = @import("casualties.zig");
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;

/// `data` does not export these by name.
const Weapon = @typeInfo(@FieldType(data.UnitProfile, "weapons")).pointer.child;
const WeaponPhase = @FieldType(Weapon, "phase");

pub const AttackSpec = struct {
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    phase: WeaponPhase,
    /// Models in Range with a Visible target Model, or the spotter (R-058).
    acting_models: []const Event.ModelRef,
    /// One bit per attacking Model at Long Range.
    long_range_models: u32,
    /// Close combat: the other Units the Batch is split between.
    pools_for: []const ids.UnitId = &.{},
    /// IMPACT (X) Y and HITS X (Y) start at the Armour Roll.
    impact: ?Impact = null,
    hits: ?Hits = null,
    casualty_rule: casualties.Rule,

    pub const Impact = struct {
        dice_per_model: u8,
        target_number: u8,
    };

    pub const Hits = struct {
        count: u8,
        damage: u8,
    };
};

pub const AttackResolution = struct {
    spec: AttackSpec,
};

pub fn start(exec: *Exec, spec: AttackSpec) Exec.Error!void {
    _ = exec;
    _ = spec;
}

pub fn @"resume"(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
