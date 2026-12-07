//! Ids shared by the engine's types. Plain integers so they cross JSON as numbers.

/// 0 or 1: the seat at the table.
pub const PlayerId = u8;
pub const UnitId = u16;
/// Index into `Unit.models`.
pub const ModelIndex = u16;
/// Index into `Map.terrain`.
pub const TerrainId = u16;

pub const player_count = 2;
