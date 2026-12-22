//! Ability behaviour is code (ADR-0001). Each `AbilityId` is implemented by the declaration of
//! the same name in exactly one file: `common.zig` when cards of several Factions name it, else
//! a file of its Faction under `abilities/<faction>/`: that of the Unit that prints it (a variant's
//! with its base Unit; a Summoned Unit card's in `summoned.zig`), else `faction_cards.zig` or
//! `tactical_cards.zig`, or the file of its mechanic (`creep.zig`, `arrival.zig`, `who_acts.zig`).
//! A missing or doubled one is a compile error, as is one whose kind is not the one its card
//! prints.

const std = @import("std");
const builtin = @import("builtin");
const data = @import("data");
const command = @import("command.zig");
const content = @import("content.zig");
const effect = @import("effect.zig");
const geometry = @import("geometry.zig");
const place_file = @import("abilities/place.zig");
const summon_file = @import("abilities/summon.zig");
const ids = @import("ids.zig");
const trigger_file = @import("trigger.zig");
const arrival_file = @import("abilities/arrival.zig");
const AbilityResolution = @import("abilities/ctx.zig").AbilityResolution;
const Ctx = @import("abilities/ctx.zig").Ctx;
const Exec = @import("exec.zig").Exec;
const Modifiers = @import("attack/sequence.zig").Modifiers;
const Question = @import("rules/question.zig").Question;
const Reader = @import("abilities/reader.zig").Reader;
const Rejection = @import("rejection.zig").Rejection;
const Token = @import("token.zig").Token;
const tokens = @import("abilities/tokens.zig");
const Trigger = trigger_file.Trigger;
const TriggerKind = trigger_file.TriggerKind;

pub const ability_files = .{
    @import("abilities/common.zig"),
    @import("abilities/terran/faction_cards.zig"),
    @import("abilities/terran/firebat.zig"),
    @import("abilities/terran/goliath.zig"),
    @import("abilities/terran/jim_raynor.zig"),
    @import("abilities/terran/marauder.zig"),
    @import("abilities/terran/marine.zig"),
    @import("abilities/terran/medic.zig"),
    @import("abilities/terran/nova.zig"),
    @import("abilities/terran/raven.zig"),
    @import("abilities/terran/shared.zig"),
    @import("abilities/terran/siege_tank.zig"),
    @import("abilities/terran/summoned.zig"),
    @import("abilities/terran/tactical_cards.zig"),
    @import("abilities/terran/tauren_marine.zig"),
    @import("abilities/zerg/arrival.zig"),
    @import("abilities/zerg/bile_launcher.zig"),
    @import("abilities/zerg/creep.zig"),
    @import("abilities/zerg/defiler.zig"),
    @import("abilities/zerg/faction_cards.zig"),
    @import("abilities/zerg/hydralisk.zig"),
    @import("abilities/zerg/kerrigan.zig"),
    @import("abilities/zerg/queen.zig"),
    @import("abilities/zerg/ravager.zig"),
    @import("abilities/zerg/roach.zig"),
    @import("abilities/zerg/shared.zig"),
    @import("abilities/zerg/stukov.zig"),
    @import("abilities/zerg/summoned.zig"),
    @import("abilities/zerg/tactical_cards.zig"),
    @import("abilities/zerg/zagara.zig"),
    @import("abilities/zerg/zergling.zig"),
    @import("abilities/protoss/adept.zig"),
    @import("abilities/protoss/alarak.zig"),
    @import("abilities/protoss/artanis.zig"),
    @import("abilities/protoss/faction_cards.zig"),
    @import("abilities/protoss/high_templar.zig"),
    @import("abilities/protoss/immortal.zig"),
    @import("abilities/protoss/reaver.zig"),
    @import("abilities/protoss/sentry.zig"),
    @import("abilities/protoss/shared.zig"),
    @import("abilities/protoss/slayer.zig"),
    @import("abilities/protoss/stalker.zig"),
    @import("abilities/protoss/summoned.zig"),
    @import("abilities/protoss/tactical_cards.zig"),
    @import("abilities/protoss/tassadar.zig"),
    @import("abilities/protoss/who_acts.zig"),
    @import("abilities/protoss/zealot.zig"),
    @import("abilities/protoss/zeratul.zig"),
};

/// Rules 2.7 ability types, and what the engine calls on each.
pub const Ability = struct {
    kind: Kind,
    /// False for an ability not written yet.
    implemented: bool = true,
    /// Active and reaction: the ability's own conditions on the named targets (range, line of
    /// sight, statuses). Phase, cost, how often, Reserves and activation are the engine's.
    check: ?*const fn (reader: *const Reader, use: Use) ?Rejection = null,
    resolve: ?*const fn (ctx: *Ctx, use: Use) Ctx.Error!void = null,
    /// A reaction is offered on these; otherwise `on` runs on these.
    triggers: []const TriggerKind = &.{},
    eligible: ?*const fn (reader: *const Reader, occasion: Occasion) bool = null,
    /// A card's Reaction whose text names the Unit it is for ("That Unit gains"): the answer
    /// must name this one, and the use counts against it (rules 10.2).
    for_unit: ?*const fn (trigger: Trigger) ids.UnitId = null,
    on: ?*const fn (ctx: *Ctx, occasion: Occasion) Ctx.Error!void = null,
    /// A passive's answers about its owner, and the meaning of any Effect whose `source` is this
    /// ability, on whatever Unit carries it.
    answer: ?*const fn (reader: *const Reader, holder: Holder, question: *Question) void = null,
    /// A Reaction that redirects a declared Ranged Attack to its Unit; `Trigger.Attack` names
    /// the Units it could.
    redirects: bool = false,
    /// An Effect of this source takes over a declared Ranged Attack: what it changes about the
    /// attack, or null where `carrier` does not take it (`attack/intercept.zig`).
    intercept: ?*const fn (
        reader: *const Reader,
        carrier: ids.UnitId,
        attack: Trigger.Attack,
    ) ?Modifiers = null,
    /// `on` also runs for the tokens this ability set (`Occasion.token`), though the Unit that
    /// set them is gone.
    listens_from_token: bool = false,
    /// A passive or Effect that also answers about Units other than its own.
    aura: bool = false,
    /// A variable cost: the resources this use pays. Null is the printed cost.
    cost: ?*const fn (reader: *const Reader, use: Use) u8 = null,
    /// How many choices a modal ability has: `Use.option` is below it.
    option_count: u8 = 1,
    /// What `check` wants `Use.targets` to name, one or more of; null: nothing. The UI aims by
    /// it; listing probes only it.
    target_kind: ?command.TargetKind = null,
    /// An Active Ability aimed at what cannot be tried out (a point, a path, several things):
    /// it is listed as usable without asking `check`, which otherwise must accept no target or
    /// one Unit, Marker or card.
    open_aim: bool = false,
    /// The part of `check` that no target, point or path changes (the action still to take, the
    /// Unit Unengaged). Listing asks it, `open_aim` or not, and offers nothing it refuses: an
    /// ability listed after the action keeps the Unit Turn open. It must not read `Use.targets`
    /// or `Use.path`. Using the ability asks only `check`, so `check` must call it too.
    gate: ?*const fn (reader: *const Reader, use: Use) ?Rejection = null,
    /// Why no target or path could make a use legal now, as a `gate` would say, but asked only for
    /// the players' list (`query.usableAbilities`): the browser then ends a Unit Turn that has
    /// nothing else (#79). R-053 still counts it, or stored command logs would stop replaying;
    /// at a new rules version it can become part of `gate`.
    futile: ?*const fn (reader: *const Reader, use: Use) ?Rejection = null,
    /// Usable while its Unit is in Reserves, and its `round_ending` `on` runs then (Shuttle).
    in_reserves: bool = false,
    /// It reads `Use.path`; a command giving one to any other ability is refused.
    takes_path: bool = false,
    /// How the path it reads is judged, for the previews (`query/movement.zig`). Its resolve
    /// reads the same values.
    path_rule: PathRule = .none,
    /// What the path of the `ability_input` this ability asks for does, for the previews: the
    /// answer's own code reads the same. An ability that takes a path itself has none.
    answer_path: AnswerPath = .none,
    /// Its Unit targets may be the player's own Units hidden in Reserves (Closed Lists), shown
    /// before the use names them (ADR-0012).
    own_reserves_targets: bool = false,
    /// It lets a Unit arrive other than from its own Entry Edge: whether this arrival may be
    /// made, and on what terms (`abilities/arrival.zig`). Asked of a Unit in Reserves too.
    arrive: ?*const fn (reader: *const Reader, arrival: Arrival) Permit = null,

    pub const Kind = data.AbilityText.Kind;

    /// What an ability's path is, as a preview judges it.
    pub const PathRule = union(enum) {
        /// A Move Action of at most this many 1/100 inch, by ordinary Move rules.
        move: i32,
        /// PLACE (X): `distance` in 1/100 inch.
        place: struct { distance: i32, rule: place_file.Rule = .{} },
        /// SUMMON of this Unit, any number of Models, in Base contact with a Model of the acting
        /// Unit.
        summon: data.UnitProfileId,
        /// MORPH: one Model of this card in Base contact with the acting Unit, out of
        /// Engagement Range and 1" of any enemy.
        morph: data.UnitProfileId,
        /// A Unit of this card set where the card's text says (R-127); `rule` is the one its
        /// resolve passes on, and its `check` judges the end.
        set_unit: struct { profile: data.UnitProfileId, rule: summon_file.Rule },
        /// It reads no path: `takes_path` is false.
        none,
    };

    /// What the path of an answer sets.
    pub const AnswerPath = union(enum) {
        none,
        /// The acting Unit's Models are set on the centre of its token of this kind (R-106).
        at_token: Token.Kind,
        /// The acting Unit's Models are set Within Coherency distance of its token (R-145).
        near_token: Token.Kind,
        /// The Nova on the battlefield is set Within Coherency distance of the Unit that owns
        /// the ability (R-199).
        near_owner,
    };

    /// An ability not written yet: refused when used, never offered, silent otherwise.
    pub fn todo(kind: Kind) Ability {
        return .{ .kind = kind, .implemented = false, .check = refuse, .eligible = Ability.never };
    }

    /// An `eligible` that is never so.
    pub fn never(_: *const Reader, _: Occasion) bool {
        return false;
    }

    /// A `resolve` that does nothing: its use only counts and pays.
    pub fn nothing(_: *Ctx, _: Use) Ctx.Error!void {}

    /// An ability written, but that sets tokens of `kinds` while the data gives one of them no
    /// size (#22): `todo` until it does, in tests too. Its code stays in the file's
    /// `<name>_written`, which tests reach through `sizeTokensForTest`.
    pub fn sizedBy(comptime kinds: []const Token.Kind, comptime written: Ability) Ability {
        comptime var sized = true;
        inline for (kinds) |kind| {
            if (tokens.dataBase(kind) == null) sized = false;
        }
        return awaitingSize(sized, written);
    }

    /// `written` when `sized`, else `todo` of its kind.
    pub fn awaitingSize(sized: bool, written: Ability) Ability {
        return if (sized) written else todo(written.kind);
    }
};

/// Tests only: set while a test runs the abilities that wait on a token size (`Ability.sizedBy`)
/// as written, the way `ability` gives them once the data has the sizes.
var written_for_test: if (builtin.is_test) bool else void = if (builtin.is_test) false else {};

/// Tests only: give every token kind `radius` (null: none) and, with one, make `ability` give
/// the written code of the abilities that set tokens. Call again with null to undo.
pub fn sizeTokensForTest(radius: ?i32) void {
    tokens.test_radius = radius;
    writtenForTest(radius != null);
}

/// Tests only: `ability` gives the written code of the abilities that wait on a token size, for
/// a test that sets its tokens itself. Call again with false to undo.
pub fn writtenForTest(on: bool) void {
    written_for_test = on;
}

fn writtenImplementation(comptime name: []const u8) ?Ability {
    @setEvalBranchQuota(1_000_000);
    inline for (ability_files) |file| {
        if (@hasDecl(file, name ++ "_written")) return @field(file, name ++ "_written");
    }
    return null;
}

/// Where the engine gets an ability's code: `ability`, or a test's own.
pub const Lookup = fn (data.AbilityId) Ability;

pub const Arrival = arrival_file.Arrival;
pub const Permit = arrival_file.Permit;

/// A trigger as it reaches one ability.
pub const Occasion = struct {
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    trigger: Trigger,
    /// The Unit carrying `effect`.
    carrier: ?ids.UnitId = null,
    /// The Effect whose source is asked, when it is not a card or Unit that is.
    effect: ?effect.Effect = null,
    /// The first of the tokens `owner` set, when they are what is asked.
    token: ?u16 = null,
};

/// Who is asked a Question.
pub const Holder = union(enum) {
    /// A passive on its Unit or card.
    owner: struct { player: ids.PlayerId, owner: command.AbilityOwner },
    effect: struct { unit: ids.UnitId, effect: effect.Effect },
    /// An aura on a token the ability placed.
    token: Token,

    /// The Unit a passive sits on; null for a passive on a card, or an Effect or token.
    pub fn ownerUnit(holder: Holder) ?ids.UnitId {
        return switch (holder) {
            .owner => |held| held.owner.unitOrNull(),
            .effect, .token => null,
        };
    }

    /// The Unit an Effect is on; null when something else is asked.
    pub fn carrier(holder: Holder) ?ids.UnitId {
        return switch (holder) {
            .effect => |held| held.unit,
            .owner, .token => null,
        };
    }

    /// The Effect that is asked; null when something else is.
    pub fn heldEffect(holder: Holder) ?effect.Effect {
        return switch (holder) {
            .effect => |held| held.effect,
            .owner, .token => null,
        };
    }
};

/// One use of an Active Ability or Reaction.
pub const Use = struct {
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    /// The Activated Unit; null for a Reaction.
    acting_unit: ?ids.UnitId,
    targets: []const command.Target,
    trigger: ?Trigger = null,
    /// Resources paid for a variable cost.
    paid: u8 = 0,
    /// Which of a modal ability's choices.
    option: u8 = 0,
    /// Where the ability sets Models, when the command says.
    path: ?command.LeaderPath = null,
    /// Beside `targets`: which way the token at each point faces (R-195).
    facings: []const geometry.Facing = &.{},
    /// A query: more points follow, so too few is not refused.
    partial: bool = false,

    /// Whether the use's point count is wrong for an ability that takes `count`.
    pub fn countRefused(use: Use, count: usize) bool {
        return use.targets.len > count or (!use.partial and use.targets.len < count);
    }

    /// Which way the token at `targets[index]` faces; `fallback` when the command names none.
    pub fn facingAt(use: Use, index: usize, fallback: geometry.Facing) geometry.Facing {
        return if (index < use.facings.len) use.facings[index] else fallback;
    }

    /// The Activated Unit, else the one whose ability it is (for an Effect's `on`, the Unit that
    /// made it). None for a card's ability.
    pub fn sourceUnit(use: Use) ?ids.UnitId {
        return use.acting_unit orelse use.owner.unitOrNull();
    }
};

pub fn ability(id: data.AbilityId) Ability {
    return switch (id) {
        inline else => |tag| blk: {
            if (builtin.is_test and written_for_test) {
                if (writtenImplementation(@tagName(tag))) |written| break :blk written;
            }
            break :blk implementation(@tagName(tag));
        },
    };
}

fn implementation(comptime name: []const u8) Ability {
    inline for (ability_files) |file| {
        if (@hasDecl(file, name)) return @field(file, name);
    }
    unreachable;
}

/// What is wrong with a written ability's hooks for its kind, or null.
fn flaw(written: Ability) ?[]const u8 {
    if (!written.implemented) return null;
    if (written.takes_path and written.answer_path != .none) {
        return "has an answer path and takes a path";
    }
    // The previews read `path_rule`, the command check `takes_path`: they must agree.
    if (written.takes_path == (written.path_rule == .none)) {
        return "has takes_path and path_rule that disagree";
    }
    if (written.kind == .reaction) {
        if (written.triggers.len == 0) return "has no triggers";
        if (written.eligible == null) return "has no eligible";
        if (written.resolve == null) return "has no resolve";
        if (written.on != null) return "is a reaction with on";
        return null;
    }
    if (written.kind == .active) {
        if (written.check == null) return "has no check";
        if (written.resolve == null) return "has no resolve";
        // The listing cannot try a path out, so it would never offer the ability.
        if (written.takes_path and !written.open_aim) return "takes a path without open_aim";
        if (aimFlaw(written)) |wrong| return wrong;
    }
    if (written.triggers.len > 0 and written.on == null) return "has triggers but no on";
    if (written.triggers.len == 0 and written.on != null) return "has on but no triggers";
    return null;
}

/// Listing tries only Units, Markers and cards (`query/abilities.zig accepts`).
fn aimFlaw(written: Ability) ?[]const u8 {
    const kind = written.target_kind orelse {
        const unaimed = written.open_aim and !written.takes_path;
        return if (unaimed) "has open_aim with nothing to aim" else null;
    };
    return switch (kind) {
        .unit, .marker, .card => null,
        .model, .point, .token, .edge => if (written.open_aim)
            null
        else
            "aims at what listing cannot try without open_aim",
    };
}

fn refuse(_: *const Reader, _: Use) ?Rejection {
    return .ability_not_implemented;
}

fn expectPrintedKind(printed: data.AbilityText) void {
    const written = implementation(@tagName(printed.id));
    if (written.kind != printed.kind) {
        @compileError("ability kind differs from its card: " ++ @tagName(printed.id));
    }
    if ((printed.impact != null) != (printed.id == .devastating_charge)) {
        @compileError("only Devastating Charge prints IMPACT: " ++ @tagName(printed.id));
    }
}

comptime {
    @setEvalBranchQuota(1_000_000);
    for (@typeInfo(data.AbilityId).@"enum".field_names) |name| {
        var found: u8 = 0;
        for (ability_files) |file| {
            if (@hasDecl(file, name)) found += 1;
        }
        if (found == 0) @compileError("ability has no implementation: " ++ name);
        if (found > 1) @compileError("ability implemented in more than one file: " ++ name);
    }
    for (std.enums.values(data.AbilityId)) |id| {
        const written = implementation(@tagName(id));
        if (flaw(written)) |wrong| @compileError("ability " ++ @tagName(id) ++ " " ++ wrong);
    }
    const cards = content.tables(.current);
    for (cards.units) |profile| {
        for (profile.abilities) |printed| expectPrintedKind(printed);
        for (profile.upgrades) |upgrade| {
            if (upgrade.ability) |printed| expectPrintedKind(printed);
        }
    }
    for (cards.faction_cards) |card| for (card.abilities) |printed| expectPrintedKind(printed);
    for (cards.tactical_cards) |card| for (card.abilities) |printed| expectPrintedKind(printed);
    for (cards.creep_cards) |card| for (card.abilities) |printed| expectPrintedKind(printed);
    for (cards.virus_cards) |card| for (card.abilities) |printed| expectPrintedKind(printed);
}

/// Calls `check` on every ability text of the current rules version.
fn eachText(check: *const fn (data.AbilityText) anyerror!void) !void {
    const cards = comptime content.tables(.current);
    inline for (cards.units) |profile| {
        for (profile.abilities) |text| try check(text);
        for (profile.upgrades) |upgrade| if (upgrade.ability) |text| try check(text);
    }
    inline for (cards.faction_cards) |card| for (card.abilities) |text| try check(text);
    inline for (cards.tactical_cards) |card| for (card.abilities) |text| try check(text);
    inline for (cards.creep_cards) |card| for (card.abilities) |text| try check(text);
    inline for (cards.virus_cards) |card| for (card.abilities) |text| try check(text);
}

fn impactAgreesWithText(text: data.AbilityText) !void {
    const impact = text.impact orelse return;
    var buffer: [32]u8 = undefined;
    const printed = try std.fmt.bufPrint(
        &buffer,
        "IMPACT ({d}) {d}+",
        .{ impact.dice_per_model, impact.target_number },
    );
    try std.testing.expect(std.mem.find(u8, text.text, printed) != null);
}

fn frequencyAgreesWithText(text: data.AbilityText) !void {
    const once = std.ascii.startsWithIgnoreCase(text.text, "Once per Game");
    const again = std.ascii.startsWithIgnoreCase(text.text, "REPEATABLE");
    try std.testing.expectEqual(once, text.frequency == .once_per_game);
    try std.testing.expectEqual(again, text.frequency == .repeatable);
}

test "an ability's IMPACT and frequency agree with the text the player reads" {
    @setEvalBranchQuota(1_000_000);
    try eachText(impactAgreesWithText);
    try eachText(frequencyAgreesWithText);
}

test "a Holder says which Unit it is about" {
    const owned: Holder = .{ .owner = .{ .player = 0, .owner = .{ .unit = 4 } } };
    const carded: Holder = .{ .owner = .{ .player = 0, .owner = .{ .card = 0 } } };
    const held: effect.Effect = .{ .source = .stimpack, .kind = .{ .ability_defined = .{ 0, 0 } } };
    const carried: Holder = .{ .effect = .{ .unit = 6, .effect = held } };
    try std.testing.expectEqual(4, owned.ownerUnit());
    try std.testing.expectEqual(null, carded.ownerUnit());
    try std.testing.expectEqual(null, carried.ownerUnit());
    try std.testing.expectEqual(6, carried.carrier());
    try std.testing.expectEqual(null, owned.carrier());
    try std.testing.expectEqual(held, carried.heldEffect());
    try std.testing.expectEqual(null, owned.heldEffect());
}

test "the registry finds every id" {
    for (std.enums.values(data.AbilityId)) |id| {
        try std.testing.expectEqual(null, flaw(ability(id)));
    }
    try std.testing.expectEqual(Ability.Kind.reaction, ability(.concussive_shells).kind);
    try std.testing.expectEqual(Ability.Kind.passive, ability(.devastating_charge).kind);
}

test "an ability not written yet is refused and never offered" {
    const reader: Reader = .{ .view = undefined, .arena = std.testing.allocator };
    const use: Use = .{
        .player = 0,
        .owner = .{ .unit = 1 },
        .ability = .stimpack,
        .acting_unit = 1,
        .targets = &.{},
    };
    const unwritten = Ability.todo(.active);
    try std.testing.expectEqual(Rejection.ability_not_implemented, unwritten.check.?(&reader, use));
    const occasion: Occasion = .{
        .player = 0,
        .owner = use.owner,
        .ability = .concussive_shells,
        .trigger = .unspecified,
    };
    try std.testing.expect(!Ability.todo(.reaction).eligible.?(&reader, occasion));
}

test "a written ability must have what its kind is called with" {
    try std.testing.expectEqual(null, flaw(.{ .kind = .passive }));
    try std.testing.expectEqualStrings("has no check", flaw(.{ .kind = .active }).?);
    const checked: Ability = .{ .kind = .active, .check = refuse };
    try std.testing.expectEqualStrings("has no resolve", flaw(checked).?);
    try std.testing.expectEqualStrings("has no triggers", flaw(.{ .kind = .reaction }).?);
    const triggered: Ability = .{ .kind = .reaction, .triggers = &.{.charge_declared} };
    try std.testing.expectEqualStrings("has no eligible", flaw(triggered).?);
    const pathed: Ability = .{ .kind = .passive, .takes_path = true };
    try std.testing.expect(flaw(pathed) != null);
    const ruled: Ability = .{ .kind = .passive, .path_rule = .{ .morph = .ravager } };
    try std.testing.expect(flaw(ruled) != null);
    const answering: Ability = .{
        .kind = .passive,
        .takes_path = true,
        .path_rule = .{ .move = 100 },
        .answer_path = .near_owner,
    };
    try std.testing.expectEqualStrings(
        "has an answer path and takes a path",
        flaw(answering).?,
    );
}

test "a passive has triggers exactly when it has on" {
    const waiting: Ability = .{ .kind = .passive, .triggers = &.{.round_started} };
    try std.testing.expectEqualStrings("has triggers but no on", flaw(waiting).?);
    var heard: Ability = .{ .kind = .passive, .on = ignore };
    try std.testing.expectEqualStrings("has on but no triggers", flaw(heard).?);
    heard.triggers = &.{.round_started};
    try std.testing.expectEqual(null, flaw(heard));
}

fn ignore(_: *Ctx, _: Occasion) Ctx.Error!void {}

test "an ability that sets a token the data gives no size is not implemented (#22)" {
    const reader: Reader = .{ .view = undefined, .arena = std.testing.allocator };
    const use: Use = .{
        .player = 0,
        .owner = .{ .unit = 1 },
        .ability = .stimpack,
        .acting_unit = 1,
        .targets = &.{},
    };
    const written: Ability = .{ .kind = .active, .check = ignoreCheck, .resolve = ignoreResolve };
    const waiting = Ability.awaitingSize(false, written);
    try std.testing.expect(!waiting.implemented);
    try std.testing.expectEqual(Ability.Kind.active, waiting.kind);
    try std.testing.expectEqual(Rejection.ability_not_implemented, waiting.check.?(&reader, use));
    try std.testing.expect(Ability.awaitingSize(true, written).implemented);
    try std.testing.expectEqual(null, flaw(waiting));
}

test "the abilities that still wait on a token size are exactly these" {
    @setEvalBranchQuota(1_000_000);
    // No ability waits on a size.
    const expected: std.EnumSet(data.AbilityId) = .initMany(&.{});
    inline for (std.enums.values(data.AbilityId)) |id| {
        if (comptime writtenImplementation(@tagName(id)) != null) {
            try std.testing.expectEqual(expected.contains(id), !ability(id).implemented);
        } else {
            try std.testing.expect(!expected.contains(id));
        }
    }
}

fn ignoreCheck(_: *const Reader, _: Use) ?Rejection {
    return null;
}

fn ignoreResolve(_: *Ctx, _: Use) Ctx.Error!void {}
