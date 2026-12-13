//! Validation of usernames, emails, passwords and settings: what the browser sends is checked
//! here before it is stored. Each check returns null or what is wrong.

const std = @import("std");
const api = @import("api");
const users = @import("../store/users.zig");

/// Soft limits, bytes unless named otherwise: a value outside them is refused.
const username_len_min = 3;
pub const username_len_max = 24;
const email_len_min = 3;
const email_len_max = 254;
pub const password_len_min = 8;
pub const password_len_max = 128;
const dice_hold_ms_max = api.settings_dice_hold_ms_max;
const key_code_len_max = api.settings_key_code_bytes_max;
/// Validation rule, not a limit: the number of drawn player icons (PRODUCT G4: 20+). Ids from 0
/// up to it are valid; raise it when more icons are made.
pub const icon_id_count = 64;
const percent_max = api.settings_volume_percent_max;
const game_speed_percent_min = api.settings_game_speed_percent_min;
const game_speed_percent_max = api.settings_game_speed_percent_max;
const hover_delay_ms_max = api.settings_hover_delay_ms_max;

const print = std.fmt.comptimePrint;
const username_length_message = print(
    "Use {d} to {d} characters.",
    .{ username_len_min, username_len_max },
);
const password_length_message = print(
    "Use {d} to {d} characters.",
    .{ password_len_min, password_len_max },
);
const volume_message = print("Volumes go from 0 to {d}.", .{percent_max});
const speed_message = print("Game speed goes from {d}x to {d}x.", .{
    @as(f32, game_speed_percent_min) / 100,
    @as(f32, game_speed_percent_max) / 100,
});
const hover_message = print("Hover delay is at most {d} ms.", .{hover_delay_ms_max});

const dice_message = print("Dice stay on screen at most {d} ms.", .{dice_hold_ms_max});

pub const Problem = struct { field: []const u8, message: []const u8 };

pub fn checkUsername(username: []const u8) ?Problem {
    const length: Problem = .{ .field = "username", .message = username_length_message };
    if (username.len < username_len_min) return length;
    if (username.len > username_len_max) return length;
    for (username) |char| {
        if (std.ascii.isAlphanumeric(char)) continue;
        if (char == ' ' or char == '-' or char == '_') continue;
        return .{ .field = "username", .message = "Use letters, digits, spaces, - and _." };
    }
    const spaces: Problem = .{ .field = "username", .message = "Remove the extra spaces." };
    if (username[0] == ' ' or username[username.len - 1] == ' ') return spaces;
    if (std.mem.find(u8, username, "  ") != null) return spaces;
    // The name shown for a deleted account, and the names guests are given, must not be
    // claimable.
    if (std.ascii.eqlIgnoreCase(username, users.deleted_username) or isGuestName(username)) {
        return .{ .field = "username", .message = "That username is taken." };
    }
    return null;
}

/// "guest", an optional space, - or _, then digits only, in any case.
pub fn isGuestName(username: []const u8) bool {
    const word = "guest";
    if (!std.ascii.startsWithIgnoreCase(username, word)) return false;
    var digits = username[word.len..];
    if (digits.len > 0 and std.mem.findScalar(u8, " -_", digits[0]) != null) digits = digits[1..];
    for (digits) |char| {
        if (!std.ascii.isDigit(char)) return false;
    }
    return digits.len > 0;
}

pub fn checkIcon(icon_id: u16) ?Problem {
    if (icon_id < icon_id_count) return null;
    return .{ .field = "icon_id", .message = "Choose one of the icons." };
}

pub fn checkEmail(email: []const u8) ?Problem {
    const problem: Problem = .{ .field = "email", .message = "Enter a valid email address." };
    if (email.len < email_len_min or email.len > email_len_max) return problem;
    // No spaces or control bytes: the address ends up in logs and mail headers.
    for (email) |char| {
        if (char <= ' ' or char == 0x7f) return problem;
    }
    const at = std.mem.findScalar(u8, email, '@') orelse return problem;
    const domain = email[at + 1 ..];
    if (at == 0 or std.mem.findScalar(u8, domain, '@') != null) return problem;
    const dot = std.mem.findScalarLast(u8, domain, '.') orelse return problem;
    if (dot == 0 or dot == domain.len - 1) return problem;
    return null;
}

pub fn checkPassword(password: []const u8, field: []const u8) ?Problem {
    const problem: Problem = .{ .field = field, .message = password_length_message };
    if (password.len < password_len_min) return problem;
    if (password.len > password_len_max) return problem;
    return null;
}

pub fn checkSettings(settings: api.Settings) ?Problem {
    inline for (@typeInfo(api.Settings.Audio).@"struct".field_names) |name| {
        if (@field(settings.audio, name) > percent_max) {
            return .{ .field = "settings.audio", .message = volume_message };
        }
    }
    const speed = settings.video.game_speed_percent;
    if (speed < game_speed_percent_min or speed > game_speed_percent_max) {
        return .{ .field = "settings.video", .message = speed_message };
    }
    if (settings.video.hover_delay_ms > hover_delay_ms_max) {
        return .{ .field = "settings.video", .message = hover_message };
    }
    if (settings.gameplay.dice_hold_ms > dice_hold_ms_max) {
        return .{ .field = "settings.gameplay", .message = dice_message };
    }
    inline for (@typeInfo(api.Settings.Controls).@"struct".field_names) |name| {
        if (!isKeyCode(@field(settings.controls, name))) {
            return .{ .field = "settings.controls", .message = "That key cannot be bound." };
        }
    }
    return null;
}

fn isKeyCode(code: []const u8) bool {
    if (code.len > key_code_len_max) return false;
    for (code) |char| {
        if (!std.ascii.isAscii(char)) return false;
    }
    return true;
}

test "usernames" {
    const longest: [24]u8 = @splat('a');
    for ([_][]const u8{ "abc", "Commander Mira", "a_b-9", &longest }) |name| {
        try std.testing.expectEqual(null, checkUsername(name));
    }
    const too_long: [25]u8 = @splat('a');
    const bad = [_][]const u8{ "ab", &too_long, " abc", "abc ", "a  b", "a.b", "é-e" };
    for (bad) |name| try std.testing.expectEqualStrings("username", checkUsername(name).?.field);
}

test "the name of a deleted account cannot be taken" {
    for ([_][]const u8{ "Deleted account", "deleted ACCOUNT" }) |name| {
        try std.testing.expectEqualStrings("username", checkUsername(name).?.field);
    }
}

test "icons are a fixed set" {
    try std.testing.expectEqual(null, checkIcon(0));
    try std.testing.expectEqual(null, checkIcon(icon_id_count - 1));
    try std.testing.expectEqualStrings("icon_id", checkIcon(icon_id_count).?.field);
    try std.testing.expect(checkIcon(std.math.maxInt(u16)) != null);
}

test "emails" {
    try std.testing.expectEqual(null, checkEmail("a@b.co"));
    const local: [250]u8 = @splat('a');
    const bad = [_][]const u8{
        "",        "a@b",      "ab.co", "@b.co", "a@@b.co",
        "a@b.co@", "a b@c.de", "a@.co", "a@b.",  local ++ "@b.co",
    };
    for (bad) |email| try std.testing.expectEqualStrings("email", checkEmail(email).?.field);
}

test "passwords are 8 to 128 bytes, reported on the given field" {
    try std.testing.expectEqual(null, checkPassword("12345678", "password"));
    try std.testing.expect(checkPassword("1234567", "password") != null);
    const long: [129]u8 = @splat('x');
    try std.testing.expectEqual(null, checkPassword(long[0..128], "password"));
    const problem = checkPassword(&long, "new_password").?;
    try std.testing.expectEqualStrings("new_password", problem.field);
}

test "settings stay in range" {
    try std.testing.expectEqual(null, checkSettings(.{}));
    var settings: api.Settings = .{};
    settings.audio.music_percent = 101;
    try std.testing.expectEqualStrings("settings.audio", checkSettings(settings).?.field);
    settings = .{};
    for ([_]u16{ 24, 401 }) |speed| {
        settings.video.game_speed_percent = speed;
        try std.testing.expect(checkSettings(settings) != null);
    }
    settings = .{};
    settings.video.hover_delay_ms = 2001;
    try std.testing.expect(checkSettings(settings) != null);
    settings = .{};
    settings.gameplay.dice_hold_ms = 2001;
    try std.testing.expectEqualStrings("settings.gameplay", checkSettings(settings).?.field);
    const long: [25]u8 = @splat('K');
    for ([_][]const u8{ &long, "Ké" }) |code| {
        settings = .{};
        settings.controls.grid = code;
        try std.testing.expectEqualStrings("settings.controls", checkSettings(settings).?.field);
    }
}

test "names shaped like a guest's cannot be taken" {
    for ([_][]const u8{ "Guest 123456", "guest-9", "GUEST_42", "Guest7" }) |name| {
        try std.testing.expectEqualStrings("username", checkUsername(name).?.field);
    }
    for ([_][]const u8{ "Guest", "Guesty", "Guest Star", "Guest--2", "Guest 1a" }) |name| {
        try std.testing.expectEqual(null, checkUsername(name));
    }
}
