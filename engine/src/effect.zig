//! Statuses a Unit has, and the effects abilities leave on it.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");

const Weapon = @import("content.zig").Weapon;
pub const WeaponKeyword = @typeInfo(@FieldType(Weapon, "keywords")).pointer.child;
pub const WeaponPhase = @FieldType(Weapon, "phase");

/// Hard limit: effects on one Unit. The same source replaces, so only a bug piles up this many.
pub const effects_per_unit_max = 32;

/// Append fields; never reorder.
pub const Statuses = struct {
    burrowed: bool = false,
    hidden: bool = false,
    siege_mode: bool = false,
    stationary: bool = false,
    shielded: bool = false,
    infestation: bool = false,
};

pub const StatusKind = std.meta.FieldEnum(Statuses);

pub const Effect = struct {
    /// The same source on one Unit replaces (R-047).
    source: data.AbilityId,
    /// Who made it (Coordinated Strike's tank).
    from_unit: ?ids.UnitId = null,
    kind: Kind,
    expires: Expiry = .end_of_round,

    pub const Expiry = enum {
        end_of_round,
        end_of_phase,
        end_of_activation,
        stay_in_play,
        end_of_attack,
        end_of_game,
        /// Until its Unit next declares an action.
        until_action,
    };

    /// What `phase_cleaned_up` keeps; it drops every other Effect without an event.
    pub const kept_by_phase_cleanup: []const Expiry = &.{
        .end_of_round,
        .stay_in_play,
        .end_of_game,
        .until_action,
    };
    /// What `round_cleaned_up` keeps; it drops every other Effect without an event.
    pub const kept_by_round_cleanup: []const Expiry = &.{
        .stay_in_play,
        .end_of_game,
        .until_action,
    };

    pub const Kind = union(enum) {
        /// Keywords: the highest of each applies (R-046).
        buff: Change,
        debuff: Change,
        /// Flat; stacks across sources.
        modifier: SignedChange,
        weapon_keyword: KeywordGrant,
        /// Meaning known only to the source ability.
        ability_defined: [2]u32,
        /// TOUGH (X) on the Unit carrying it.
        tough: u8,
        /// DODGE (X) on the Unit carrying it.
        dodge: u8,
        /// A Status the Unit has while it carries this.
        status_grant: StatusKind,
        /// BUFF and DEBUFF on weapons rather than on the Unit.
        weapon_buff: WeaponChange,
        weapon_debuff: WeaponChange,
        /// The Unit may use this ability though it is used up, until the Effect expires
        /// (Microfactory).
        use_again: data.AbilityId,
    };

    pub const Characteristic = enum {
        speed,
        armour,
        evade,
        hit,
        rate_of_attack,
        damage,
        size,
        hit_points,
        range,
    };

    pub const WeaponChange = struct {
        /// Null is every weapon.
        weapon: ?data.WeaponId,
        /// Null is weapons of either Phase.
        phase: ?WeaponPhase = null,
        change: Change,
        /// For the next weapon used only.
        first_only: bool = false,
    };

    pub const Change = struct {
        characteristic: Characteristic,
        amount: u8,
    };

    pub const SignedChange = struct {
        characteristic: Characteristic,
        amount: i8,
    };

    pub const KeywordGrant = struct {
        /// Null grants it to every weapon.
        weapon: ?data.WeaponId,
        keyword: WeaponKeyword,
        /// Null is weapons of either Phase.
        phase: ?WeaponPhase = null,
        /// For the next weapon used only.
        first_only: bool = false,
    };
};
