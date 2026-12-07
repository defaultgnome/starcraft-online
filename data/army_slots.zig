//! Army Slots (rules 9.1.5): Faction and Tactical Cards open them, Units fill them.

pub const ArmySlot = enum { core, elite, support, air, hero };

/// Slots a card opens, per Army Slot.
pub const ArmySlots = struct {
    core: u8 = 0,
    elite: u8 = 0,
    support: u8 = 0,
    air: u8 = 0,
    hero: u8 = 0,
};
