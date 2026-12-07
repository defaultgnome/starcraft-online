//! A Unit's Characteristics as passives and effects change them. None is worked out yet.

const ids = @import("../ids.zig");
const Reader = @import("../abilities/reader.zig").Reader;

/// What passives and effects are asked. No question exists yet.
pub const Question = union(enum) {};

/// Always null today.
pub fn speed(reader: *const Reader, unit: ids.UnitId) ?u8 {
    _ = reader;
    _ = unit;
    return null;
}
