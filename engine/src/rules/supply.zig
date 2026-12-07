//! Supply of Units and players. Nothing is counted yet.

const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;

/// Always 0 today.
pub fn currentSupply(reader: *const Reader, unit: ids.UnitId) u8 {
    _ = reader;
    _ = unit;
    return 0;
}

/// Always null (unlimited) today.
pub fn supplyPool(view: *const GameView) ?u16 {
    _ = view;
    return null;
}

/// Always null (unlimited) today.
pub fn availableSupply(reader: *const Reader, player: ids.PlayerId) ?i32 {
    _ = reader;
    _ = player;
    return null;
}

/// Always false today.
pub fn tacticalMass(reader: *const Reader, unit: ids.UnitId) bool {
    _ = reader;
    _ = unit;
    return false;
}
