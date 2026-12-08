//! The rules reads on a Reader, as tests call them: `engine.rules.characteristics.speed(&reader,
//! unit)`. Everything here is a function of the view and the abilities' code.

pub const characteristics = @import("rules/characteristics.zig");
pub const ask = @import("rules/ask.zig");
pub const question = @import("rules/question.zig");
pub const tally = @import("rules/tally.zig");
pub const supply = @import("rules/supply.zig");
pub const loadout = @import("rules/loadout.zig");
pub const marker_control = @import("rules/marker_control.zig");
pub const Reader = @import("abilities/reader.zig").Reader;
