//! Tests of the engine through its public interface, on hand-built battlefields.

test {
    _ = @import("game_scenario.zig");
    _ = @import("scenario.zig");
    _ = @import("game/abilities.zig");
    _ = @import("game/attack.zig");
    _ = @import("game/casualties.zig");
    _ = @import("game/charge.zig");
    _ = @import("game/close_combat.zig");
    _ = @import("game/draft.zig");
    _ = @import("game/flow.zig");
    _ = @import("game/fuzz.zig");
    _ = @import("game/missions.zig");
    _ = @import("game/movement.zig");
    _ = @import("game/ranged.zig");
    _ = @import("game/reactions.zig");
    _ = @import("game/replay.zig");
    _ = @import("game/scoring.zig");
    _ = @import("game/stress.zig");
    _ = @import("game/view.zig");
    _ = @import("geometry/battlefield.zig");
    _ = @import("geometry/elevation.zig");
    _ = @import("geometry/line_of_sight.zig");
    _ = @import("geometry/measuring.zig");
    _ = @import("geometry/paths.zig");
    _ = @import("geometry/placement.zig");
    _ = @import("geometry/traversal.zig");
    _ = @import("query.zig");
}
