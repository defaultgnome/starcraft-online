//! Tests of the engine through its public interface, on hand-built battlefields.

test {
    _ = @import("scenario.zig");
    _ = @import("geometry/battlefield.zig");
    _ = @import("geometry/elevation.zig");
    _ = @import("geometry/line_of_sight.zig");
    _ = @import("geometry/measuring.zig");
    _ = @import("geometry/paths.zig");
    _ = @import("geometry/placement.zig");
    _ = @import("geometry/traversal.zig");
    _ = @import("query.zig");
}
