//! Gather the Resources.
//! It scores nothing yet.

const ids = @import("../ids.zig");
const Mission = @import("../missions.zig").Mission;
const Reader = @import("../abilities/reader.zig").Reader;

pub const mission: Mission = .{ .score = score };

fn score(reader: *const Reader, player: ids.PlayerId, round: u8) u16 {
    _ = reader;
    _ = player;
    _ = round;
    return 0;
}
