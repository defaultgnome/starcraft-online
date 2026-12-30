//! Serves the built web app from `config.static_dir`, with `index.html` for every path the
//! client router owns.

const std = @import("std");
const App = @import("App.zig");
const Exchange = @import("http.zig").Exchange;

/// Hard limit, bytes: only a broken build ships a bigger file.
const file_size_max = 16 * 1024 * 1024;
const cache_forever = "public, max-age=31536000, immutable";

// Gap: reads the file on every request; there is no cache.
pub fn serve(app: *App, ex: *Exchange, path: []const u8) !void {
    const relative = relativePath(path) orelse return ex.fail(.not_found, "Not found.", null);
    const cwd = std.Io.Dir.cwd();
    var dir = cwd.openDir(app.io, app.config.static_dir, .{}) catch |err| switch (err) {
        error.FileNotFound => return notBuilt(ex),
        else => return err,
    };
    defer dir.close(app.io);
    if (try read(app.io, ex, dir, relative)) |bytes| {
        // Vite puts a content hash in every name under assets/.
        const hashed = std.mem.startsWith(u8, relative, "assets/");
        return ex.file(contentType(relative), if (hashed) cache_forever else "no-cache", bytes);
    }
    const index = try read(app.io, ex, dir, "index.html") orelse return notBuilt(ex);
    ex.file(contentType("index.html"), "no-cache", index);
}

fn notBuilt(ex: *Exchange) error{Handled} {
    return ex.fail(.not_found, "The web app is not built.", null);
}

/// The path inside the static directory, or null for one that could leave it.
fn relativePath(path: []const u8) ?[]const u8 {
    if (std.mem.find(u8, path, "..") != null) return null;
    if (std.mem.findScalar(u8, path, 0) != null) return null;
    // Windows separators, drive letters and UNC shares are paths on some hosts.
    if (std.mem.findAny(u8, path, "\\:") != null) return null;
    const relative = std.mem.trimStart(u8, path, "/");
    if (path.len - relative.len > 1) return null;
    return if (relative.len == 0) "index.html" else relative;
}

/// Null when there is no such file.
fn read(io: std.Io, ex: *Exchange, dir: std.Io.Dir, path: []const u8) !?[]const u8 {
    return dir.readFileAlloc(io, path, ex.arena, .limited(file_size_max)) catch |err|
        switch (err) {
            error.FileNotFound, error.IsDir, error.NotDir, error.NameTooLong => null,
            else => err,
        };
}

fn contentType(path: []const u8) []const u8 {
    const types = std.StaticStringMap([]const u8).initComptime(.{
        .{ ".html", "text/html; charset=utf-8" },
        .{ ".js", "text/javascript; charset=utf-8" },
        .{ ".css", "text/css; charset=utf-8" },
        .{ ".json", "application/json" },
        .{ ".wasm", "application/wasm" },
        .{ ".svg", "image/svg+xml" },
        .{ ".png", "image/png" },
        .{ ".webp", "image/webp" },
        .{ ".mp3", "audio/mpeg" },
        .{ ".woff2", "font/woff2" },
    });
    return types.get(std.Io.Dir.path.extension(path)) orelse "application/octet-stream";
}

test "paths stay inside the static directory" {
    try std.testing.expectEqualStrings("index.html", relativePath("/").?);
    try std.testing.expectEqualStrings("assets/a.js", relativePath("/assets/a.js").?);
    try std.testing.expectEqual(null, relativePath("//etc/passwd"));
    try std.testing.expectEqual(null, relativePath("/C:/x"));
    try std.testing.expectEqual(null, relativePath("/c:\\x"));
    try std.testing.expectEqual(null, relativePath("//server/share"));
    try std.testing.expectEqual(null, relativePath("/a\\..\\b"));
    try std.testing.expectEqual(null, relativePath("/../secret"));
    try std.testing.expectEqual(null, relativePath("/a\x00"));
}

test "content type follows the extension" {
    try std.testing.expectEqualStrings("application/wasm", contentType("engine.wasm"));
    try std.testing.expectEqualStrings("audio/mpeg", contentType("assets/a.mp3"));
    try std.testing.expectEqualStrings("image/webp", contentType("assets/a.webp"));
    try std.testing.expectEqualStrings("application/octet-stream", contentType("LICENSE"));
}
