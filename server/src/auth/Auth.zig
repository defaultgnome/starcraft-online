//! Sessions: who a cookie token belongs to. The cookie holds 32 random bytes as base64url;
//! the database holds their sha256.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");
const sessions = @import("../store/sessions.zig");
const users = @import("../store/users.zig");
const base64 = std.base64.url_safe_no_pad;

const Auth = @This();

const secret_len = 32;
const token_len = base64.Encoder.calcSize(secret_len);

pub const Token = [token_len]u8;
pub const Hash = sessions.Hash;
pub const lifetime_s = sessions.lifetime_s;

io: std.Io,
store: *Store,

pub fn init(io: std.Io, store: *Store) Auth {
    return .{ .io = io, .store = store };
}

pub fn deinit(auth: *Auth) void {
    auth.* = undefined;
}

/// A new session's cookie value; null where `sessions.create` refuses.
pub fn createSession(
    auth: *Auth,
    user_id: api.UserId,
    password_hash: ?[]const u8,
    now_s: u32,
) !?Token {
    var secret: [secret_len]u8 = undefined;
    try auth.io.randomSecure(&secret);
    var token: Token = undefined;
    _ = base64.Encoder.encode(&token, &secret);
    const hash = hashOf(&secret);
    if (!try sessions.create(auth.store, &hash, user_id, password_hash, now_s)) return null;
    return token;
}

pub fn verify(auth: *Auth, token: []const u8, now_s: u32) !?sessions.Verified {
    const hash = tokenHash(token) orelse return null;
    return sessions.verify(auth.store, &hash, now_s);
}

pub fn endSession(auth: *Auth, token: []const u8) !void {
    const hash = tokenHash(token) orelse return;
    try sessions.delete(auth.store, &hash);
}

/// `endSession` for a caller that holds the hash, not the token.
pub fn endSessionByHash(auth: *Auth, hash: *const Hash) !void {
    try sessions.delete(auth.store, hash);
}

/// `verify` for a caller that holds the hash.
pub fn verifyHash(auth: *Auth, hash: *const Hash, now_s: u32) !?sessions.Verified {
    return sessions.verify(auth.store, hash, now_s);
}

pub fn anyLive(auth: *Auth, user_id: api.UserId, now_s: u32) !bool {
    return sessions.anyLive(auth.store, user_id, now_s);
}

pub fn touchGuest(auth: *Auth, hash: *const Hash, now_s: u32) !void {
    try sessions.touchGuest(auth.store, hash, now_s);
}

/// Ends every session of the user except `keep_token`'s; null ends them all.
pub fn endOtherSessions(auth: *Auth, user_id: api.UserId, keep_token: ?[]const u8) !void {
    const keep: ?sessions.Hash = if (keep_token) |token| tokenHash(token) else null;
    try sessions.deleteOthers(auth.store, user_id, if (keep) |*hash| hash else null);
}

/// 32 random bytes in the shape of a session token, so `tokenHash` reads it.
pub fn newToken(io: std.Io) !Token {
    var secret: [secret_len]u8 = undefined;
    try io.randomSecure(&secret);
    var token: Token = undefined;
    _ = base64.Encoder.encode(&token, &secret);
    return token;
}

/// Null for a cookie that cannot be one of our tokens.
pub fn tokenHash(token: []const u8) ?sessions.Hash {
    if (token.len != token_len) return null;
    var secret: [secret_len]u8 = undefined;
    base64.Decoder.decode(&secret, token) catch return null;
    return hashOf(&secret);
}

fn hashOf(secret: *const [secret_len]u8) sessions.Hash {
    var hash: sessions.Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(secret, &hash, .{});
    return hash;
}

test "only a created token verifies, until the session ends" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    var auth = Auth.init(std.testing.io, &store);
    const id = try users.insert(&store, .{ .username = "Mira" }, 0);
    const token = (try auth.createSession(id, null, 0)).?;
    try std.testing.expectEqual(id, (try auth.verify(&token, 1)).?.user_id);
    try std.testing.expectEqual(null, try auth.verify("nonsense", 1));
    const unknown: Token = @splat('A');
    try std.testing.expectEqual(null, try auth.verify(&unknown, 1));
    const other = (try auth.createSession(id, null, 0)).?;
    try auth.endOtherSessions(id, &token);
    try std.testing.expectEqual(null, try auth.verify(&other, 1));
    try auth.endSession(&token);
    try std.testing.expectEqual(null, try auth.verify(&token, 1));
}
