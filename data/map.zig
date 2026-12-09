//! Schema of one battlefield map (ARCHITECTURE §6.1, §6.7): its size and terrain pieces. Each
//! `maps/<map>.zon` file is typed by `Map`. The terrain mirrors the engine's `Battlefield` and
//! `Terrain` field for field, so a map loads into the engine's load check without translation
//! (`Battlefield.fromMap`). Lengths and
//! coordinates are in 1/100 inch from the battlefield's top-left corner, x right and y down.

pub const Map = struct {
    name: []const u8,
    /// 1/100 inch, e.g. 5400 for a 54" Standard battlefield.
    width: i32,
    height: i32,
    /// Names the background picture, stretched over the battlefield; the engine ignores it.
    art: ?[]const u8 = null,
    /// A piece's `on` is an index into this list.
    terrain: []const Terrain,
};

pub const Terrain = struct {
    /// Convex polygon with positive winding, the order the engine requires.
    footprint: []const Point,
    /// Rules Size, as the engine's `Terrain.size`.
    size: u8,
    kind: Kind,
    /// Index of the piece this one is stacked on; Effective Size adds the parent's.
    on: ?u16 = null,
    /// Segments along one footprint edge where elevation changes.
    access_points: []const Segment = &.{},
    /// Equality label, not an index: pieces with the same value are the convex parts of one
    /// physical piece (R-023).
    group: ?u16 = null,
    /// Names the artwork to draw; the engine ignores it.
    art: ?[]const u8 = null,

    pub const Kind = enum { wall, platform, ramp, grass };
};

pub const Point = struct {
    x: i32,
    y: i32,
};

pub const Segment = struct {
    a: Point,
    b: Point,
};
