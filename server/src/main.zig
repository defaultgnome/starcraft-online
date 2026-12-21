//! Server entry point: wiring only. Builds the implementations, injects them, starts.
//! `server` serves; `server seed` fills a development database and exits.

const std = @import("std");
const envelope = @import("envelope");
const Config = @import("config.zig").Config;
const App = @import("App.zig");
const http = @import("http.zig");
const seed = @import("seed.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const seeding = args.len == 2 and std.mem.eql(u8, args[1], "seed");
    if (args.len > 1 and !seeding) {
        std.log.err("usage: server [seed]", .{});
        std.process.exit(2);
    }
    const config = Config.fromEnv(init.environ_map) catch |err| {
        std.log.err("{s}", .{Config.describe(err)});
        std.process.exit(2);
    };

    // On the heap: `App` holds the socket registry, too large for the main thread's stack.
    const app = try init.gpa.create(App);
    defer init.gpa.destroy(app);
    try app.init(init.io, init.gpa, config);
    defer app.deinit();

    if (seeding) return seed.run(app);
    try http.serve(app);
}

test {
    _ = envelope;
    _ = @import("config.zig");
    _ = @import("App.zig");
    _ = @import("http.zig");
    _ = @import("routes.zig");
    _ = @import("static.zig");
    _ = seed;
    _ = @import("auth/Auth.zig");
    _ = @import("auth/sign_out.zig");
    _ = @import("auth/password.zig");
    _ = @import("auth/rate_limit.zig");
    _ = @import("auth/account.zig");
    _ = @import("auth/account_handlers.zig");
    _ = @import("auth/account_handlers_test.zig");
    _ = @import("auth/guest.zig");
    _ = @import("auth/guest_test.zig");
    _ = @import("auth/verify_handlers.zig");
    _ = @import("auth/reset_handlers.zig");
    _ = @import("auth/discord_handlers.zig");
    _ = @import("auth/discord.zig");
    _ = @import("auth/email.zig");
    _ = @import("lists/handlers.zig");
    _ = @import("lists/validate.zig");
    _ = @import("profiles/handlers.zig");
    _ = @import("lobby/Lobby.zig");
    _ = @import("lobby/invite.zig");
    _ = @import("lobby/handlers.zig");
    _ = @import("lobby/handlers_test.zig");
    _ = @import("games/handlers_test.zig");
    _ = @import("auth/sign_in_test.zig");
    _ = @import("notify/registry.zig");
    _ = @import("notify/channel_name.zig");
    _ = @import("lobby/channel.zig");
    _ = @import("notify/hub.zig");
    _ = @import("store/Store.zig");
    _ = @import("store/sqlite.zig");
    _ = @import("store/users.zig");
    _ = @import("store/sessions.zig");
    _ = @import("store/email_tokens.zig");
    _ = @import("store/lists.zig");
    _ = @import("store/history.zig");
    _ = @import("store/games.zig");
    _ = @import("store/game_log.zig");
    _ = @import("store/retention.zig");
    _ = @import("rooms/clock.zig");
    _ = @import("rooms/entry.zig");
    _ = @import("rooms/setup.zig");
    _ = @import("rooms/room_test.zig");
    _ = @import("rooms/channel_test.zig");
}
