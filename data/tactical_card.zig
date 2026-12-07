//! Schema of one Tactical Card (rules 5.3, 9.1.5): bought with Vespene Gas, opens Army Slots.
//! Each `cards/tactical/<faction>/<card>.zon` file is typed by `TacticalCard`.

const AbilityText = @import("ability_text.zig").AbilityText;
const ArmySlots = @import("army_slots.zig").ArmySlots;
const Faction = @import("faction.zig").Faction;
const FactionCardId = @import("faction_card_id.zig").FactionCardId;

pub const TacticalCardId = @import("tactical_card_id.zig").TacticalCardId;

pub const TacticalCard = struct {
    id: TacticalCardId,
    name: []const u8,
    faction: Faction,
    wave: u8,
    cost_gas: u16,
    /// Only one copy may be in an army.
    unique: bool = false,
    /// The army must use this Faction Card to include the card.
    faction_card_required: ?FactionCardId = null,
    slots: ArmySlots,
    /// Resource the card gives when Exhausted (rules 10.5.1).
    resource: u8,
    abilities: []const AbilityText,
};
