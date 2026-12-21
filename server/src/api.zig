//! The HTTP API and the lobby channel (ARCHITECTURE §10). The server encodes these with
//! std.json; `zig build gen` writes web/src/gen/api.d.ts from them.
const std = @import("std");
const data = @import("data");
const envelope = @import("envelope");

pub const UserId = u32;
pub const ListId = u32;
pub const TableId = u32;
pub const GameId = u32;
pub const Faction = @FieldType(data.UnitProfile, "faction");
pub const UnitProfileId = data.UnitProfileId;

pub const UpgradeId = data.UpgradeId;
pub const FactionCardId = data.FactionCardId;
pub const TacticalCardId = data.TacticalCardId;
pub const CreepCardId = data.CreepCardId;
pub const VirusCardId = data.VirusCardId;
pub const MissionCardId = data.MissionCardId;
pub const DeploymentCardId = data.DeploymentCardId;
pub const EngagementScale = @FieldType(data.MissionCard, "engagement_scale");

/// What a list or table is limited by: an Engagement Scale, or Custom limits (not a scale).
/// Mirrors engine `lists.TableSettings` field for field (a test keeps them equal); api cannot
/// embed that type, because the generated api.d.ts would declare `TableSettings` twice.
pub const Limits = union(enum) { scale: EngagementScale, custom: CustomLimits };
/// R-010: each limit is set on its own.
pub const CustomLimits = struct { minerals_max: u32, gas_max: u32 };
pub const MapId = data.MapId;

// ---- limits: the web reads them from the generated limits.ts ----
/// Soft limit, bytes.
pub const list_name_bytes_max = 40;
/// Soft limit.
pub const saved_list_units_max = 30;
/// Soft limit.
pub const saved_list_tactical_cards_max = 20;
/// Soft limit, Minerals of a Custom list or table. Engine `TableSettings.Custom` holds a `u16`.
pub const list_minerals_max = 50_000;
/// Soft limit, Vespene Gas of a Custom list or table.
pub const list_gas_max = 10_000;
/// Soft limit, bytes.
pub const table_name_bytes_max = 40;
/// Soft limit, minutes per player.
pub const table_clock_minutes_max = 600;
/// Soft limit, percent: each volume.
pub const settings_volume_percent_max = 100;
/// Soft limits, percent.
pub const settings_game_speed_percent_min = 25;
pub const settings_game_speed_percent_max = 400;
/// Soft limit, milliseconds.
pub const settings_hover_delay_ms_max = 2000;
/// Soft limit, milliseconds: how long rolled dice stay on screen.
pub const settings_dice_hold_ms_max = 2000;
/// Soft limit, bytes: one key code.
pub const settings_key_code_bytes_max = 24;

// ---- failures: every non-2xx response body ----
pub const FailureCode = enum {
    invalid_input, // 400
    unauthorized, // 401
    forbidden, // 403
    not_found, // 404
    conflict, // 409 (username taken, already seated, ...)
    rate_limited, // 429
    unavailable, // 503 (feature off or not built)
    internal, // 500
};
pub const Failure = struct {
    code: FailureCode,
    /// One human sentence, shown as is.
    message: []const u8,
    /// Request field the message is about, for form highlighting.
    field: ?[]const u8,
};

pub const Health = struct { ok: bool, rules_version: []const u8 };

// ---- users ----
/// `username` is "Deleted account" when `deleted`; a deleted guest keeps its name.
pub const PublicUser = struct {
    id: UserId,
    username: []const u8,
    icon_id: u16,
    deleted: bool,
    guest: bool,
};

pub const Me = struct {
    id: UserId,
    username: []const u8,
    email: ?[]const u8,
    email_verified: bool,
    has_password: bool,
    discord_linked: bool,
    icon_id: u16,
    settings: Settings,
    created_at_s: u32,
    guest: bool,
};

/// Every field has a default: a new account and a stored partial object both decode.
pub const Settings = struct {
    theme: Faction = .terran,
    reduced_motion: bool = false,
    audio: Audio = .{},
    video: Video = .{},
    controls: Controls = .{},
    gameplay: Gameplay = .{},

    pub const Audio = struct {
        master_percent: u8 = 80,
        game_percent: u8 = 100,
        interface_percent: u8 = 100,
        music_percent: u8 = 50,
        speech_percent: u8 = 100,
        abilities_percent: u8 = 100,
    };
    pub const Video = struct {
        /// 100 is 1.00x.
        game_speed_percent: u16 = 100,
        effects: Effects = .full,
        hover_data: HoverData = .full,
        hover_delay_ms: u16 = 300,
    };
    pub const Effects = enum { full, subtle, off };
    pub const HoverData = enum { full, minimal };
    /// KeyboardEvent.code values ("Tab", "KeyS"); "" means unbound.
    pub const Controls = struct {
        ruler: []const u8 = "Tab",
        line_of_sight: []const u8 = "KeyS",
        grid: []const u8 = "KeyG",
        // Board tools no longer offered. Still sent: a tab loaded before they went reads every
        // key it knew. Drop once no such tab can be left open.
        effects: []const u8 = "KeyE",
        zones: []const u8 = "KeyZ",
    };
    pub const Gameplay = struct {
        always_show_reserve: bool = false,
        always_show_killed: bool = false,
        show_dice_rolls: bool = true,
        /// How long rolled dice stay on screen; 0 shows none.
        dice_hold_ms: u16 = 1700,
        instant_dice: bool = false,
        turn_sound: bool = true,
    };
};

pub const RegisterRequest = struct {
    username: []const u8,
    email: []const u8,
    password: []const u8,
};
/// `login` is a username or an email.
pub const LoginRequest = struct { login: []const u8, password: []const u8 };
/// Whole-object update: the web sends the full current values.
pub const MeUpdate = struct { username: []const u8, icon_id: u16, settings: Settings };
pub const PasswordChange = struct { current_password: []const u8, new_password: []const u8 };
pub const AccountDelete = struct { confirm_username: []const u8 };
pub const EmailToken = struct { token: []const u8 };
pub const ResetRequest = struct { email: []const u8 };
pub const ResetConfirm = struct { token: []const u8, password: []const u8 };

// ---- lists ----
pub const ListUnit = struct {
    profile: UnitProfileId,
    models: u8,
    upgrades: []const UpgradeId = &.{},
};
pub const ListInput = struct {
    name: []const u8,
    faction: Faction,
    limits: Limits,
    units: []const ListUnit,
    faction_card: ?FactionCardId = null,
    tactical_cards: []const TacticalCardId = &.{},
    /// Zerg only.
    creep_card: ?CreepCardId = null,
    /// Zerg only.
    virus_card: ?VirusCardId = null,
    /// Rules 9.2: 2 each for a legal list; a list being built may hold fewer.
    mission_cards: []const MissionCardId = &.{},
    deployment_cards: []const DeploymentCardId = &.{},
};
pub const ArmyList = struct {
    id: ListId,
    name: []const u8,
    faction: Faction,
    limits: Limits,
    units: []const ListUnit,
    faction_card: ?FactionCardId,
    tactical_cards: []const TacticalCardId,
    creep_card: ?CreepCardId,
    virus_card: ?VirusCardId,
    mission_cards: []const MissionCardId,
    deployment_cards: []const DeploymentCardId,
    /// Composition Options plus upgrades of the units, under the current rules version.
    minerals: u32,
    /// False when the stored list no longer parses under the current content: its units and cards
    /// are dropped. It can be listed, edited and deleted, not played.
    playable: bool,
    updated_at_s: u32,
};
pub const ListSummary = struct {
    id: ListId,
    name: []const u8,
    faction: Faction,
    limits: Limits,
    minerals: u32,
};
pub const ListValidation = struct { legal: bool, problems: []const []const u8 };

// ---- profiles, history, leaderboard ----
pub const GameResult = enum { win, loss, draw };
pub const GameStatus = enum { setup, live, saved, finished, abandoned };
pub const Record = struct { games: u32, wins: u32, losses: u32 };
pub const FactionRecord = struct { faction: Faction, record: Record };
pub const Profile = struct {
    user: PublicUser,
    joined_at_s: u32,
    last_seen_at_s: ?u32,
    record: Record,
    by_faction: []const FactionRecord,
    win_streak: u32,
    win_streak_best: u32,
};
pub const HistorySide = struct { user: PublicUser, faction: Faction, vp: u32, result: ?GameResult };
pub const HistoryEntry = struct {
    game_id: GameId,
    status: GameStatus,
    ranked: bool,
    /// False when the stored game no longer parses under the current content: `scale`, `me` and
    /// `opponent` (but the opponent's user) are neutral placeholders.
    readable: bool,
    /// Null: a Custom game.
    scale: ?EngagementScale,
    created_at_s: u32,
    ended_at_s: ?u32,
    me: HistorySide,
    opponent: HistorySide,
};
pub const HistoryPage = struct { entries: []const HistoryEntry, next_before: ?GameId };
/// `GET /api/games/:id/export.json`, finished games only, so the seed may leave the server here
/// (ARCHITECTURE.md 6.5, ADR-0029). The stored JSON texts are passed on as they are, so a game
/// written under older content still exports.
pub const GameExport = struct {
    game_id: GameId,
    status: GameStatus,
    rules_version: []const u8,
    ranked: bool,
    created_at_s: u32,
    ended_at_s: ?u32,
    settings_json: []const u8,
    /// The game's PRNG seed as lowercase hex, so the game can be replayed and checked. Null
    /// after a loss on time that may still be played on (ADR-0029).
    seed: ?[]const u8,
    /// The engine Setup the game began with; null for a game stored before rooms.
    setup_json: ?[]const u8,
    /// In seat order.
    players: []const GameExportPlayer,
    /// In `seq` order; empty while no room has logged any.
    commands: []const GameExportCommand,
};
pub const GameExportPlayer = struct {
    user_id: UserId,
    faction: []const u8,
    /// The list as it was when the game started.
    list_json: []const u8,
    vp: u32,
    /// Null until the game is finished.
    result: ?GameResult,
};
pub const GameExportCommand = struct {
    seq: u32,
    /// Null for the server's own entries (clock, timers).
    user_id: ?UserId,
    ts_s: u32,
    command_json: []const u8,
    events_json: []const u8,
};
/// `GET /api/games/:id`: what a client needs to join a game's channel.
pub const GameInfo = struct {
    game_id: GameId,
    status: GameStatus,
    rules_version: []const u8,
    ranked: bool,
    /// "game:<id>", on the socket at `ws`.
    channel: []const u8,
    ws: []const u8,
    /// Indexed by seat.
    players: [2]GameInfoPlayer,
    /// The caller's; null when they do not play in it.
    seat: ?u8,
    /// Per player; null is no clock.
    clock_minutes: ?u32,
};
pub const GameInfoPlayer = struct { user: PublicUser, faction: Faction };
/// `GET /api/me/game`: the caller's newest `live` game, or one lost on time that can be played on.
pub const ActiveGame = struct { game_id: ?GameId };
pub const LeaderboardEntry = struct { rank: u32, user: PublicUser, record: Record };

// ---- tables (lobby) ----
pub const TableSettings = struct {
    limits: Limits,
    /// Per player; null is no clock.
    clock_minutes: ?u32,
    ranked: bool,
    map: MapId,
    /// Invite only: hidden from the table list, joined with the invite code.
    private: bool,
    /// Closed Lists: each side's undeployed Units are hidden from the other (rules 9.1.10).
    closed_lists: bool = false,
};
pub const Seat = struct { user: PublicUser, list: ?ListSummary, ready: bool };
pub const TableStatus = enum { waiting, ready, started };
/// A table opened from a saved game: its lists, limits and Battlefield are that game's, and
/// the game it starts is unranked.
pub const TableResume = struct {
    game_id: GameId,
    /// The saved game's seat the host takes; the other player takes the other.
    host_side: u8,
    /// The saved game's other player; under Closed Lists only they may take the other seat.
    opponent_id: UserId,
    /// What each table seat plays.
    factions: [2]Faction,
};
pub const Table = struct {
    id: TableId,
    name: []const u8,
    host_id: UserId,
    /// Seat 0 is the host.
    seats: [2]?Seat,
    settings: TableSettings,
    status: TableStatus,
    /// Only sent to seated players.
    invite_code: ?[]const u8,
    created_at_s: u32,
    /// Null for a new game.
    resumed: ?TableResume,
};
pub const TableCreate = struct { name: []const u8, settings: TableSettings };
pub const TableJoin = struct { invite_code: ?[]const u8 };
pub const SeatUpdate = struct { list_id: ?ListId, ready: bool };
pub const TableStarted = struct { table_id: TableId, game_id: GameId };

/// Server -> client messages on the "lobby" channel. Clients send `subscribe` and `unsubscribe`
/// (ClientEnvelope, envelope.zig); every subscribe is answered with a fresh `snapshot` at the
/// channel's current `seq`. A snapshot resets the client's last seq, even downward (a server
/// restart restarts it); later messages rise, with gaps for changes not addressed to the client.
pub const LobbyMessage = union(enum) {
    snapshot: Snapshot,
    table_upserted: TableUpserted,
    table_removed: TableRemoved,
    table_started: TableStarted,
    online: Online,

    pub const Snapshot = struct {
        tables: []const Table,
        online_count: u32,
        /// The viewer's table that started lately: a tab that reconnects keeps its redirect. A
        /// client may get it here and then again as `table_started`: it redirects once.
        started: ?TableStarted,
    };
    pub const TableUpserted = struct { table: Table };
    pub const TableRemoved = struct { table_id: TableId };
    pub const Online = struct { count: u32 };
};
pub const LobbyEnvelope = envelope.Envelope(LobbyMessage);

test "a table with an empty seat encodes inside a lobby envelope" {
    const message: LobbyEnvelope = .{
        .channel = "lobby",
        .seq = 3,
        .message = .{ .table_upserted = .{ .table = .{
            .id = 1,
            .name = "Ashfall",
            .host_id = 7,
            .seats = .{ .{
                .user = .{
                    .id = 7,
                    .username = "Mira",
                    .icon_id = 0,
                    .deleted = false,
                    .guest = false,
                },
                .list = null,
                .ready = false,
            }, null },
            .settings = .{
                .limits = .{ .scale = .skirmish },
                .clock_minutes = null,
                .ranked = false,
                .map = .hollowmere_divide,
                .private = false,
            },
            .status = .waiting,
            .invite_code = null,
            .created_at_s = 9,
            .resumed = null,
        } } },
    };
    const encoded = try std.json.Stringify.valueAlloc(std.testing.allocator, message, .{});
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings(
        \\{"channel":"lobby","seq":3,"type":"table_upserted","payload":{"table":{"id":1,
    ++
        \\"name":"Ashfall","host_id":7,"seats":[{"user":{"id":7,"username":"Mira","icon_id":0,
    ++
        \\"deleted":false,"guest":false},"list":null,"ready":false},null],
    ++
        \\"settings":{"limits":{"scale":"skirmish"},"clock_minutes":null,
    ++
        \\"ranked":false,"map":"hollowmere_divide",
    ++
        \\"private":false,"closed_lists":false},
    ++
        \\"status":"waiting","invite_code":null,"created_at_s":9,"resumed":null}}}
    , encoded);
}
