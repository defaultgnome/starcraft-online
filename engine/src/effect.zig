//! Statuses a Unit has, and the effects abilities leave on it.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");

const Weapon = @import("content.zig").Weapon;
pub const WeaponKeyword = @typeInfo(@FieldType(Weapon, "keywords")).pointer.child;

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

    pub const Expiry = enum { end_of_round, end_of_phase, end_of_activation, stay_in_play };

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
        /// The weapon's printed name; null grants it to every weapon.
        weapon: ?[]const u8,
        keyword: WeaponKeyword,
    };
};
