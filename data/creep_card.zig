//! Schema of one Creep Card: a Zerg special card bought with Vespene Gas that sets the Creep
//! rules for the game. Each `cards/creep/<card>.zon` file is typed by `CreepCard`.

const AbilityText = @import("ability_text.zig").AbilityText;
const FactionCardId = @import("faction_card_id.zig").FactionCardId;

pub const CreepCardId = @import("creep_card_id.zig").CreepCardId;

pub const CreepCard = struct {
    id: CreepCardId,
    name: []const u8,
    cost_gas: u16,
    /// Only one copy may be in an army.
    unique: bool = false,
    /// The army must use this Faction Card to include the card.
    faction_card_required: ?FactionCardId = null,
    abilities: []const AbilityText,
};
