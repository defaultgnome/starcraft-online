//! Schema of one Faction Card (rules 5.4): the army's Subfaction, starting Army Slots and
//! resource. Each `cards/faction/<faction>/<card>.zon` file is typed by `FactionCard`.

const AbilityText = @import("ability_text.zig").AbilityText;
const ArmySlots = @import("army_slots.zig").ArmySlots;
const Faction = @import("faction.zig").Faction;

pub const FactionCardId = @import("faction_card_id.zig").FactionCardId;

pub const FactionCard = struct {
    id: FactionCardId,
    name: []const u8,
    faction: Faction,
    wave: u8,
    slots: ArmySlots,
    /// Resource the card gives when Exhausted (rules 10.5.1).
    resource: u8,
    abilities: []const AbilityText,
};
