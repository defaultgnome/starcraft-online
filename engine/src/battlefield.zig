//! The battlefield (a game's map): a rectangle from (0, 0) to (width, height) in 1/100 inch,
//! plus terrain. Not called `Map`, which would shadow JavaScript's `Map` in the generated types.

const geometry = @import("geometry.zig");

pub const Battlefield = struct {
    width: i32,
    height: i32,
    terrain: []const geometry.Terrain,
};
