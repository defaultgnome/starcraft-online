//! The WebSocket envelope (ARCHITECTURE §8). Every message on `/ws` is
//! `{ channel, seq, type, payload }`, where `type` names the message kind and `payload` is its
//! body.

const std = @import("std");
const assert = std.debug.assert;
const engine = @import("engine");
const Allocator = std.mem.Allocator;
const json = std.json;

/// Soft limit, bytes: the longest id after "game:" or "chat:"; longer channels are refused.
pub const channel_id_len_max = 64;

/// A channel is "lobby", "game:<id>" or "chat:<id>", where the id is 1 to
/// `channel_id_len_max` ASCII letters, digits, '-' or '_'.
pub fn isChannelValid(channel: []const u8) bool {
    if (std.mem.eql(u8, channel, "lobby")) return true;
    const id = if (std.mem.startsWith(u8, channel, "game:"))
        channel["game:".len..]
    else if (std.mem.startsWith(u8, channel, "chat:"))
        channel["chat:".len..]
    else
        return false;
    if (id.len == 0) return false;
    if (id.len > channel_id_len_max) return false;
    for (id) |char| {
        if (!std.ascii.isAlphanumeric(char) and char != '-' and char != '_') return false;
    }
    return true;
}

/// `GET /api/games/:id/replay`: a finished game from its first Decision, nothing hidden.
pub const Replay = struct {
    start: engine.GameView,
    /// Each command's events, in log order; a resumed game's earlier games first.
    steps: []const []const engine.Event,
};

/// A parsed envelope's `channel`, and any string in its payload, borrow the parse arena.
pub fn Envelope(comptime Message: type) type {
    return struct {
        channel: []const u8,
        seq: u32,
        message: Message,

        const Self = @This();
        /// Read by the TypeScript generator, which emits one envelope shape per message kind.
        pub const EnvelopeMessage = Message;

        pub fn jsonStringify(self: Self, writer: *json.Stringify) json.Stringify.Error!void {
            assert(isChannelValid(self.channel));
            try writer.beginObject();
            try writer.objectField("channel");
            try writer.write(self.channel);
            try writer.objectField("seq");
            try writer.write(self.seq);
            try writer.objectField("type");
            try writer.write(@tagName(self.message));
            try writer.objectField("payload");
            switch (self.message) {
                inline else => |payload| try writer.write(payload),
            }
            try writer.endObject();
        }

        pub fn jsonParse(
            allocator: Allocator,
            source: anytype,
            options: json.ParseOptions,
        ) json.ParseError(@TypeOf(source.*))!Self {
            const value = try json.innerParse(json.Value, allocator, source, options);
            return jsonParseFromValue(allocator, value, options);
        }

        pub fn jsonParseFromValue(
            allocator: Allocator,
            source: json.Value,
            options: json.ParseOptions,
        ) json.ParseFromValueError!Self {
            if (source != .object) return error.UnexpectedToken;
            const object = source.object;
            const channel = object.get("channel") orelse return error.MissingField;
            const seq = object.get("seq") orelse return error.MissingField;
            const kind = object.get("type") orelse return error.MissingField;
            const payload = object.get("payload") orelse return error.MissingField;
            // All four keys are present, so any further key is unknown.
            if (object.count() != 4) return error.UnknownField;
            if (channel != .string) return error.UnexpectedToken;
            // std.json's error set is closed; InvalidEnumTag is its "not one of the allowed
            // values" error.
            if (!isChannelValid(channel.string)) return error.InvalidEnumTag;
            if (kind != .string) return error.UnexpectedToken;
            const tag = std.meta.stringToEnum(std.meta.Tag(Message), kind.string) orelse
                return error.InvalidEnumTag;
            return .{
                .channel = channel.string,
                .seq = try json.innerParseFromValue(u32, allocator, seq, options),
                .message = try parseMessage(allocator, tag, payload, options),
            };
        }

        fn parseMessage(
            allocator: Allocator,
            tag: std.meta.Tag(Message),
            payload: json.Value,
            options: json.ParseOptions,
        ) json.ParseFromValueError!Message {
            switch (tag) {
                inline else => |known| {
                    const Payload = @FieldType(Message, @tagName(known));
                    const body = try json.innerParseFromValue(Payload, allocator, payload, options);
                    return @unionInit(Message, @tagName(known), body);
                },
            }
        }
    };
}

pub const ClientEnvelope = Envelope(ClientMessage);
pub const ServerEnvelope = Envelope(ServerMessage);

pub const NoticeEnvelope = Envelope(Notice);

pub const ClientMessage = union(enum) {
    subscribe: Subscribe,
    /// Stop following the envelope's channel. No reply; closing the socket does it for all.
    unsubscribe: Unsubscribe,
    command: CommandMessage,
    /// On a game: this seat agrees to play on untimed after a loss on time.
    play_on: PlayOn,
    /// On a game: this seat saves it, or on a ranked game proposes, accepts or withdraws.
    save: Save,
    /// On a game: this seat has seen the scoring between Rounds.
    review_ok: ReviewOk,

    /// Follow the envelope's channel. `last_seq` is the highest `seq` seen on it, 0 if none.
    pub const Subscribe = struct {
        last_seq: u32,
    };

    pub const Unsubscribe = struct {};

    pub const PlayOn = struct {};

    pub const ReviewOk = struct {};

    pub const Save = struct {
        action: enum { propose, accept, withdraw },
        /// For `accept`: the `RoomStatus.save_offer` being answered. Otherwise 0.
        offer: u32,
    };

    pub const CommandMessage = struct {
        /// Chosen by the tab; echoed back in `events.ack` or `reject.client_id`.
        client_id: u32,
        command: engine.Command,
    };
};

/// What the server says about a client message on the envelope's channel, at `seq` 0. The socket
/// stays open.
pub const Notice = union(enum) {
    refused: Refused,

    pub const Refused = struct { reason: Reason };

    pub const Reason = enum {
        /// Nobody opened that channel.
        unknown_channel,
        /// The socket follows as many channels as it may.
        too_many_subscriptions,
        /// The channel takes no commands.
        no_commands,
        /// The game's room cannot be had now: it did not rebuild, or the server is full.
        room_unavailable,
    };
};

pub const ServerMessage = union(enum) {
    /// The answer to every subscribe to a game, at the channel's `seq`: it replaces what the
    /// client held, whatever `last_seq` it had.
    view: View,
    events: Events,
    /// The room changed without a command: a clock ran out, or a player agreed to play on.
    room: RoomChange,
    /// To the sender's socket only, at `seq` 0.
    reject: Reject,
    presence: Presence,

    pub const View = struct {
        view: engine.GameView,
        room: RoomStatus,
    };

    pub const Events = struct {
        events: []const engine.Event,
        /// Hash of the receiving player's view after these events (ADR-0006), as the engine's
        /// `hashView` writes it: 16 hex digits.
        hash: []const u8,
        /// The `client_id` of the command that caused these events, for its sender.
        ack: ?u32 = null,
        /// The receiving player's `GameView.effect_options` after these events.
        effect_options: []const engine.RoundEffect = &.{},
        /// The receiving player's `GameView.choice_options` after these events.
        choice_options: []const engine.ChoiceOption = &.{},
        room: RoomStatus,
    };

    pub const RoomChange = struct {
        room: RoomStatus,
    };

    pub const Reject = struct {
        client_id: u32,
        reason: Reason,

        pub const Reason = union(enum) { engine: engine.Rejection, room: RoomRefusal };
    };

    pub const Presence = struct {
        player: engine.PlayerId,
        connected: bool,
    };
};

/// Why the room, not the rules, refuses a message.
pub const RoomRefusal = enum {
    not_seated,
    /// The game has its result and nobody plays on.
    result_recorded,
    not_allowed,
    /// The save offer accepted is no longer pending.
    offer_withdrawn,
    /// This seat has made all the save offers a game allows.
    save_offers_spent,
    /// Both players are looking at the scoring: commands wait.
    score_review,
    game_too_long,
    unavailable,
};

pub const RoomStatus = struct {
    /// Null when the table has no clock or the game plays on untimed.
    clock: ?Clock,
    /// Set once the game has a result: engine end, concede, or time. Kept during play-on.
    result: ?Result,
    /// After a loss on time: which seats agreed to play on.
    play_on: [2]bool,
    /// Both agreed: the game goes on with no clock; `result` stays.
    untimed: bool,
    /// Ended by something the log does not hold (an account deleted, a guest expired): the view
    /// does not show it. No more commands are taken, play-on included.
    closed: bool,
    /// While the game runs: which seats agreed to save it. Only a ranked game shows one seat.
    save: [2]bool,
    /// Saved: no result, and no more commands.
    saved: bool,
    /// Names the pending save offer, for `accept` to answer; 0 when none is.
    save_offer: u32,
    /// Between Rounds: the score review, until both OK or its time runs out.
    review: ?Review,
};

pub const Review = struct {
    /// Per seat: who has seen the scoring.
    ok: [2]bool,
    /// At the moment the message was built.
    remaining_ms: u32,
};

pub const Clock = struct {
    /// Per seat, at the moment the message was built. Saturates at 0.
    remaining_ms: [2]u32,
    /// Whose clock runs now (top of the decision stack); null when none runs.
    running: ?engine.PlayerId,
};

pub const Result = struct { winner: ?engine.PlayerId, reason: ResultReason };

pub const ResultReason = enum { concede, instant_win, final_score, time };

test "envelope encodes as channel, seq, type, payload" {
    const envelope: ServerEnvelope = .{
        .channel = "game:7",
        .seq = 12,
        .message = .{ .presence = .{ .player = 1, .connected = true } },
    };
    const encoded = try json.Stringify.valueAlloc(std.testing.allocator, envelope, .{});
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings(
        \\{"channel":"game:7","seq":12,"type":"presence","payload":{"player":1,"connected":true}}
    , encoded);
}

test "events carry the engine's State hash as its hex string" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const view: engine.GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
        .decisions = &.{},
    };
    const envelope: ServerEnvelope = .{
        .channel = "game:7",
        .seq = 1,
        .message = .{ .events = .{
            .room = .{
                .clock = null,
                .result = null,
                .play_on = .{ false, false },
                .untimed = false,
                .closed = false,
                .save = .{ false, false },
                .saved = false,
                .save_offer = 0,
                .review = null,
            },
            .events = &.{},
            .hash = try engine.query.hashView(arena.allocator(), &view),
        } },
    };
    const encoded = try json.Stringify.valueAlloc(arena.allocator(), envelope, .{});
    const parsed = try json.parseFromSliceLeaky(ServerEnvelope, arena.allocator(), encoded, .{});
    try std.testing.expectEqual(@as(usize, 16), parsed.message.events.hash.len);
}

test "envelope parses in any field order and round-trips" {
    const text =
        \\{"payload":{"client_id":3,"command":{"hold":{"unit":5}}},"type":"command",
        \\ "seq":0,"channel":"game:7"}
    ;
    const parsed = try json.parseFromSlice(ClientEnvelope, std.testing.allocator, text, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("game:7", parsed.value.channel);
    const command = parsed.value.message.command;
    try std.testing.expectEqual(@as(u32, 3), command.client_id);
    try std.testing.expectEqual(@as(engine.UnitId, 5), command.command.hold.unit);
}

test "unsubscribe has an empty payload; a refusal round-trips" {
    const text =
        \\{"channel":"game:7","seq":0,"type":"unsubscribe","payload":{}}
    ;
    const parsed = try json.parseFromSlice(ClientEnvelope, std.testing.allocator, text, .{});
    defer parsed.deinit();
    try std.testing.expect(parsed.value.message == .unsubscribe);
    const notice: NoticeEnvelope = .{
        .channel = "game:7",
        .seq = 0,
        .message = .{ .refused = .{ .reason = .no_commands } },
    };
    const encoded = try json.Stringify.valueAlloc(std.testing.allocator, notice, .{});
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings(
        \\{"channel":"game:7","seq":0,"type":"refused","payload":{"reason":"no_commands"}}
    , encoded);
    const back = try json.parseFromSlice(NoticeEnvelope, std.testing.allocator, encoded, .{});
    defer back.deinit();
    try std.testing.expectEqual(Notice.Reason.no_commands, back.value.message.refused.reason);
}

test "envelope rejects an unknown type and extra fields" {
    const unknown =
        \\{"channel":"lobby","seq":0,"type":"shout","payload":{}}
    ;
    const extra =
        \\{"channel":"lobby","seq":0,"type":"subscribe","payload":{"last_seq":0},"x":1}
    ;
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        error.InvalidEnumTag,
        json.parseFromSlice(ClientEnvelope, allocator, unknown, .{}),
    );
    try std.testing.expectError(
        error.UnknownField,
        json.parseFromSlice(ClientEnvelope, allocator, extra, .{}),
    );
}

test "envelope reports a missing key as MissingField" {
    const text =
        \\{"channel":"lobby","seq":0,"type":"subscribe","extra":{}}
    ;
    try std.testing.expectError(
        error.MissingField,
        json.parseFromSlice(ClientEnvelope, std.testing.allocator, text, .{}),
    );
}

test "envelope rejects a malformed channel" {
    const text =
        \\{"channel":"game:","seq":0,"type":"subscribe","payload":{"last_seq":0}}
    ;
    try std.testing.expectError(
        error.InvalidEnumTag,
        json.parseFromSlice(ClientEnvelope, std.testing.allocator, text, .{}),
    );
}

test "isChannelValid" {
    try std.testing.expect(isChannelValid("lobby"));
    try std.testing.expect(isChannelValid("game:42"));
    try std.testing.expect(isChannelValid("chat:table-7_b"));
    try std.testing.expect(!isChannelValid("lobby:1"));
    try std.testing.expect(!isChannelValid("game:"));
    try std.testing.expect(!isChannelValid("chat:a b"));
    try std.testing.expect(!isChannelValid("room:1"));
    const id_longest: [channel_id_len_max]u8 = @splat('x');
    const longest = "game:" ++ id_longest;
    try std.testing.expect(isChannelValid(longest));
    try std.testing.expect(!isChannelValid(longest ++ "x"));
}
