//! Who may read a game, for handlers.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const retention = @import("../store/retention.zig");

/// Any signed-in user may look a game up; `seat` says whether they play in it.
pub const info = games.info;
pub const activeGameOf = games.activeGameOf;
pub const liveTimedGamesOf = games.liveTimedGamesOf;
pub const Player = games.Player;
pub const createFromTable = games.createFromTable;
/// Open to anyone: only a finished game has an export.
pub const exportFinished = games.exportFinished;
/// For a room checking whether its game ended elsewhere. Unchecked: the room has already
/// found the user in a seat.
pub const loadForRoom = games.loadForRoom;
/// For the server's ticker (ADR-0032).
pub const purgeReplays = retention.purgeReplays;
