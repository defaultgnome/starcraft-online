//! Army Slots (rules 9.1.5): Faction and Tactical Cards open them, Units fill them.

/// `rockstar` is the convention-only slot: no card opens it, so only a collection holds its Unit.
pub const ArmySlot = enum { core, elite, support, hero, rockstar };

/// Slots a card opens, per Army Slot.
pub const ArmySlots = struct {
    core: u8 = 0,
    elite: u8 = 0,
    support: u8 = 0,
    hero: u8 = 0,
    rockstar: u8 = 0,
};
