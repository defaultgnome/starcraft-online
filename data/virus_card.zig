//! Schema of one Virus Card: a Zerg special card bought with Vespene Gas that Stukov's Forces
//! adds to the list (INFESTATION). Each `cards/virus/<card>.zon` file is typed by `VirusCard`.
//! No `unique` or `faction_card_required`: a list holds at most one, and only INFESTATION lets
//! one in.

const AbilityText = @import("ability_text.zig").AbilityText;

pub const VirusCardId = @import("virus_card_id.zig").VirusCardId;

pub const VirusCard = struct {
    id: VirusCardId,
    name: []const u8,
    cost_gas: u16,
    abilities: []const AbilityText,
};
