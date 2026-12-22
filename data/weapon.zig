//! Weapon profiles on Unit Cards and upgrades (rules 5.1, Part 11 keywords).

const WeaponId = @import("weapon_id.zig").WeaponId;

/// Rules 2.4.2 type tags.
pub const CombatTag = enum {
    armoured,
    biological,
    light,
    mechanical,
    psionic,
    flying,
    ground,
    infested,
};

pub const Weapon = struct {
    id: WeaponId,
    name: []const u8,
    phase: Phase,
    range: Range,
    target: Target,
    rate_of_attack: RateOfAttack,
    /// Target number on a D6 (3 means 3+).
    hit: u8,
    /// Surge triggers against a target with any of these tags; empty is the card's "-".
    surge_tags: []const CombatTag = &.{},
    /// `null` is the card's "-".
    surge_dice: ?SurgeDice = null,
    damage: u8,
    keywords: []const WeaponKeyword = &.{},

    pub const Phase = enum { assault, combat };
    pub const Target = enum { ground, flying, all };
    pub const SurgeDice = enum {
        d3,
        /// "D3+1" on the card.
        d3_plus_1,
        d6,
        /// "BT" on the card: one die per model under the Blast Template.
        blast_template,
    };
    pub const Range = union(enum) {
        inches: u8,
        /// "E" on the card: Engagement Range.
        engagement,
        /// "FT" on the card: the flamer template.
        flamer_template,
    };
    pub const RateOfAttack = union(enum) {
        dice: u8,
        /// "BT+X" on the card: models under the Blast Template plus `blast_template_plus`.
        blast_template_plus: u8,
    };
};

/// The Blast Template (D2): 5 inch. Psionic Storm and Siege Tank blasts use it.
pub const blast_template_inches: u8 = 5;

/// The Flamer Template (R-208): a straight-sided trapezoid, 8 inch long, its narrow end at the
/// attacker's base and its far end 3 inch wide. Firebat Flamer Templates use it.
pub const flamer_template_length_inches: u8 = 8;
pub const flamer_template_narrow_inches: u8 = 1;
pub const flamer_template_wide_inches: u8 = 3;

pub const WeaponKeyword = union(enum) {
    anti_evade: u8,
    bulky,
    burst_fire: BurstFire,
    concentrated_fire: u8,
    critical_hit: u8,
    indirect_fire,
    instant,
    /// LOCKED IN (X): RoA + X against a target with the Stationary Status.
    locked_in: u8,
    long_range_inches: u8,
    /// PIERCE <tag> (n): each die deals `damage` against units with `tag`.
    pierce: Pierce,
    pinpoint,
    precision: u8,
    sidearm,
    /// "SIEGE MODE Status": usable only while the Unit has the SIEGE MODE Status.
    siege_mode,
    specialist,

    pub const Pierce = struct {
        tag: CombatTag,
        damage: u8,
    };

    /// BURST FIRE Y" (X): RoA + `rate_of_attack` against a target within `range_inches`.
    pub const BurstFire = struct {
        range_inches: u8,
        rate_of_attack: u8,
    };
};
