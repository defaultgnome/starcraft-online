//! Tests only: a game set up by hand, with Units where a test wants them, then real commands
//! through `step`. It lives in the engine, so tests never reach the State, the Exec or the
//! handlers themselves: the setters write what a test needs to, and the run methods run one
//! handler below `step` for the tests of that handler. Keep the scenario where it is once a
//! method has run: an Exec and the Boards cached point into it.

const std = @import("std");
const data = @import("data");
const abilities = @import("abilities.zig");
const arrival = @import("abilities/arrival.zig");
const ability_input = @import("abilities/input.zig");
const casualties = @import("attack/casualties.zig");
const command_file = @import("command.zig");
const game = @import("game.zig");
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const notify_file = @import("abilities/notify.zig");
const player_file = @import("player.zig");
const reactions = @import("reactions.zig");
const tokens = @import("abilities/tokens.zig");
const targeting = @import("attack/targeting.zig");
const use_file = @import("abilities/use.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const Command = command_file.Command;
const Ctx = @import("abilities/ctx.zig").Ctx;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Exec = @import("exec.zig").Exec;
const GameView = @import("game_view.zig").GameView;
const MissionMarker = @import("marker.zig").MissionMarker;
const Model = @import("unit.zig").Model;
const Phase = @import("phase.zig").Phase;
const Point = geometry.Point;
const Reader = @import("abilities/reader.zig").Reader;
const Rejection = @import("rejection.zig").Rejection;
const Scratch = @import("query/Scratch.zig");
const State = @import("state.zig").State;
const Trigger = @import("trigger.zig").Trigger;
const Unit = @import("unit.zig").Unit;

const GameScenario = @This();

arena: std.heap.ArenaAllocator,
/// What `step` builds Boards in, and resets after each command.
step_scratch: std.heap.ArenaAllocator = .init(std.testing.allocator),
/// What `reader` builds Boards in, over `arena`: set when asked, as a Scenario may move.
scratch: Scratch = .{ .arena = .failing },
/// Written only in this file: tests set it up through the methods below.
state: State,
/// The Exec of the handler run last below `step`, whose events `emitted` lists.
exec: ?Exec = null,

/// An ability used by a Unit's owner.
pub const Use = struct {
    unit: ids.UnitId,
    ability: data.AbilityId,
    /// Null: the Unit's own ability.
    owner: ?command_file.AbilityOwner = null,
    targets: []const command_file.Target = &.{},
    payment: []const player_file.CardIndex = &.{},
    option: u8 = 0,
    path: ?command_file.LeaderPath = null,

    fn sent(used: Use) Command.UseAbility {
        return .{
            .unit = used.unit,
            .owner = used.owner orelse .{ .unit = used.unit },
            .ability = used.ability,
            .targets = used.targets,
            .payment = used.payment,
            .option = used.option,
            .path = used.path,
        };
    }
};

/// A Unit deployed in one go: a position to each Model.
pub const Put = struct {
    at: []const Point,
    upgrades: []const data.UpgradeId = &.{},
};

pub fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

/// Round 1, Movement Phase, no Units and no Decision pending.
pub fn init(map: Battlefield) GameScenario {
    return .{
        .arena = .init(std.testing.allocator),
        .state = .{
            .seed = 0,
            .prng = .init(0),
            .public = .{
                .rules_version = .current,
                .round = 1,
                .phase = .movement,
                .map = map,
                .units = &.{},
                .decisions = &.{},
            },
        },
    };
}

/// Also puts the token sizes and the written abilities (`sizeTokens`) back.
pub fn deinit(s: *GameScenario) void {
    abilities.sizeTokensForTest(null);
    s.step_scratch.deinit();
    s.arena.deinit();
}

// Set up

/// Runs `lookup` in place of the engine's own abilities, for passives and the abilities
/// commanded alike. Ids it does not override should fall back to `abilities.ability`.
pub fn useAbilities(s: *GameScenario, lookup: *const abilities.Lookup) void {
    s.state.lookup = lookup;
}

/// Every kind of token has `radius` (null: the data's own), and with one the abilities that
/// set tokens run as written. Undone by `deinit`.
pub fn sizeTokens(_: *GameScenario, radius: ?i32) void {
    abilities.sizeTokensForTest(radius);
}

/// The abilities that wait on a token size run as written, for a test that sets tokens itself.
/// Undone by `deinit`.
pub fn writtenAbilities(_: *GameScenario) void {
    abilities.writtenForTest(true);
}

/// A Unit of `model_count` Models waiting in Reserves. Ids count up from 1.
pub fn unit(
    s: *GameScenario,
    owner: ids.PlayerId,
    profile: data.UnitProfileId,
    model_count: u8,
    upgrades: []const data.UpgradeId,
) !ids.UnitId {
    const arena = s.arena.allocator();
    const held = s.state.public.units;
    const id: ids.UnitId = @intCast(held.len + 1);
    const card = &data.units[@backingInt(profile)];
    const radius = geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
    const models = try arena.alloc(Model, model_count);
    @memset(models, .{
        .position = .{ .x = 0, .y = 0 },
        .base = .{ .circle = .{ .radius = radius } },
        .damage = 0,
    });
    const units = try arena.alloc(Unit, held.len + 1);
    @memcpy(units[0..held.len], held);
    units[held.len] = .{
        .id = id,
        .owner = owner,
        .profile = profile,
        .deployed = false,
        .models = models,
        .upgrades = try arena.dupe(data.UpgradeId, upgrades),
    };
    s.state.public.units = units;
    return id;
}

/// A hand-built Unit, added as it is: no event, never deployed. Its id is the next one.
pub fn addUnit(s: *GameScenario, added: Unit) !ids.UnitId {
    const held = s.state.public.units;
    std.debug.assert(added.id == held.len + 1);
    s.state.public.units = try std.mem.concat(s.arena.allocator(), Unit, &.{ held, &.{added} });
    return added.id;
}

/// Swaps a Unit for `replaced`, the same id, with no event.
pub fn replaceUnit(s: *GameScenario, replaced: Unit) !void {
    const units = try s.arena.allocator().dupe(Unit, s.state.public.units);
    for (units) |*held| {
        if (held.id != replaced.id) continue;
        held.* = replaced;
        s.state.public.units = units;
        return;
    }
    unreachable;
}

/// Deploys the Unit, one position per Model.
pub fn place(s: *GameScenario, id: ids.UnitId, positions: []const Point) !void {
    var deployed = s.state.public.findUnit(id).?.*;
    std.debug.assert(positions.len == deployed.models.len);
    const models = try s.arena.allocator().dupe(Model, deployed.models);
    for (models, positions) |*model, position| model.position = position;
    deployed.models = models;
    deployed.deployed = true;
    try s.apply(.{ .unit_deployed = deployed });
}

/// A Unit with a Model at each position, deployed.
pub fn put(
    s: *GameScenario,
    owner: ids.PlayerId,
    profile: data.UnitProfileId,
    placed: Put,
) !ids.UnitId {
    const id = try s.unit(owner, profile, @intCast(placed.at.len), placed.upgrades);
    try s.place(id, placed.at);
    return id;
}

/// Seats `cards` as the player's whole hand, in place of what they held.
pub fn deal(s: *GameScenario, player: ids.PlayerId, cards: []const player_file.CardState) !void {
    const seated = try s.arena.allocator().dupe(player_file.CardState, cards);
    s.state.public.players[player].cards = seated;
}

pub fn phase(s: *GameScenario, round: u8, next: Phase) !void {
    try s.apply(.{ .phase_started = .{ .round = round, .phase = next } });
}

pub fn decide(s: *GameScenario, decision: Decision) !void {
    try s.apply(.{ .decision_pushed = decision });
}

/// Round 1, in `during`, with `player` to activate.
pub fn activation(s: *GameScenario, during: Phase, player: ids.PlayerId) !void {
    try s.phase(1, during);
    try s.decide(.{ .activation = .{ .player = player } });
}

/// `during` as the Phase (set, not started), then the Unit's owner at its Turn, before its Action.
pub fn unitTurn(s: *GameScenario, during: Phase, id: ids.UnitId) !void {
    s.setPhase(during);
    const owner = s.unitOf(id).owner;
    try s.decide(.{ .unit_turn = .{ .player = owner, .unit = id, .stage = .before_action } });
}

/// The Phase, with no `phase_started`: nothing it starts runs.
pub fn setPhase(s: *GameScenario, during: Phase) void {
    s.state.public.phase = during;
}

pub fn roster(s: *GameScenario, now: GameView.Roster) void {
    s.state.public.roster = now;
}

pub fn marker(s: *GameScenario, index: u8, now: MissionMarker) void {
    s.state.public.markers[index] = now;
}

pub fn activePlayer(s: *GameScenario, player: ?ids.PlayerId) void {
    s.state.public.active_player = player;
}

pub fn firstPlayer(s: *GameScenario, player: ids.PlayerId) void {
    s.state.public.first_player = player;
}

pub fn passed(s: *GameScenario, player: ids.PlayerId) void {
    s.state.public.players[player].passed = true;
}

pub fn reactionUsed(s: *GameScenario, player: ids.PlayerId, used: bool) void {
    s.state.public.players[player].reaction_used = used;
}

/// Drops every Decision and every Resolution that waits. Never one without the other.
pub fn clearPending(s: *GameScenario) void {
    s.state.public.decisions = &.{};
    s.state.resolving = &.{};
}

/// Keeps the first `count` Decisions. No Resolution may wait on one dropped.
pub fn keepDecisions(s: *GameScenario, count: u8) void {
    std.debug.assert(count <= s.state.public.decisions.len);
    for (s.state.resolving) |waiting| std.debug.assert(waiting.waits_on_depth <= count);
    s.state.public.decisions = s.state.public.decisions[0..count];
}

pub fn seed(s: *GameScenario, value: u64) void {
    s.state.seed = value;
    s.state.prng = .init(value);
}

/// The next rolls come up with these faces, then the PRNG is asked again.
pub fn forceDice(s: *GameScenario, faces: []const Event.DieFace) !void {
    s.state.forced_dice = try s.arena.allocator().dupe(Event.DieFace, faces);
}

// Run

pub fn apply(s: *GameScenario, event: Event) !void {
    s.scratch.forget();
    try game.apply(s.arena.allocator(), &s.state.public, event);
}

pub fn command(s: *GameScenario, player: ids.PlayerId, sent: Command) !game.StepResult {
    s.scratch.forget();
    return game.step(s.arena.allocator(), &s.step_scratch, &s.state, player, sent);
}

/// Uses the ability through `step`, sent by the Unit's owner.
pub fn use(s: *GameScenario, used: Use) !game.StepResult {
    return s.command(s.unitOf(used.unit).owner, .{ .use_ability = used.sent() });
}

// Below `step`, for the tests of one handler. Each runs on a fresh Exec over the State, and
// keeps its events for `emitted`.

/// A new Exec over the State, for the white-box tests next to the source that drive an engine
/// internal no method here reaches.
pub fn freshExec(s: *GameScenario) *Exec {
    s.scratch.forget();
    s.exec = Exec.init(s.arena.allocator(), &s.state);
    return &s.exec.?;
}

/// The handler of a use of an ability, with no `step` around it.
pub fn useNow(s: *GameScenario, used: Command.UseAbility) !?Rejection {
    return use_file.handleUse(s.freshExec(), used);
}

/// Pays for and resolves a use of an ability at once, with no Decision, no check of whose turn
/// it is and no payment: the acting Unit's ability as `used` names it.
pub fn resolve(s: *GameScenario, used: abilities.Use) !?Rejection {
    return use_file.payAndResolve(s.freshExec(), used, used.acting_unit, &.{}, &.{});
}

pub fn choose(s: *GameScenario, player: ids.PlayerId, option: u8) !?Rejection {
    return use_file.handleChoose(s.freshExec(), player, option);
}

pub fn input(s: *GameScenario, player: ids.PlayerId, answer: Command.AbilityInput) !?Rejection {
    return ability_input.handleInput(s.freshExec(), player, answer);
}

pub fn react(s: *GameScenario, player: ids.PlayerId, reacted: Command.React) !?Rejection {
    return reactions.handleReact(s.freshExec(), player, reacted);
}

/// The listening abilities hear the Trigger.
pub fn notify(s: *GameScenario, trigger: Trigger) !void {
    try notify_file.notify(s.freshExec(), trigger);
}

/// The Reactions the Trigger opens are offered.
pub fn offer(s: *GameScenario, trigger: Trigger) !void {
    try reactions.offer(s.freshExec(), trigger);
}

/// Offered and heard, as the engine does when a Trigger happens.
pub fn fire(s: *GameScenario, trigger: Trigger) !void {
    try notify_file.fire(s.freshExec(), trigger);
}

pub fn destroy(
    s: *GameScenario,
    id: ids.UnitId,
    models: []const ids.ModelIndex,
    instant: bool,
) !void {
    try casualties.destroy(s.freshExec(), id, models, instant);
}

pub const CasualtySpec = casualties.CasualtySpec;

/// Starts the removal of casualties a Unit's Damage calls for.
pub fn startCasualties(s: *GameScenario, spec: CasualtySpec) !void {
    try casualties.start(s.freshExec(), spec);
}

pub const Aim = targeting.Result;

/// What the weapon may do to the target, from `spotter`'s Model if there is one.
pub fn aim(
    s: *GameScenario,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
) !Aim {
    const reader_of = s.reader();
    return targeting.aim(&reader_of, attacker, weapon, target, spotter);
}

/// Why the weapon may not be aimed at the target, or null.
pub fn checkTarget(
    s: *GameScenario,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
) !?Rejection {
    const reader_of = s.reader();
    return targeting.checkTarget(&reader_of, attacker, weapon, target, spotter);
}

/// What may be shot with the weapon, and the dice the Batch would roll.
pub fn validTargets(s: *GameScenario, id: ids.UnitId, weapon: u8) ![]const targeting.TargetOption {
    const reader_of = s.reader();
    return targeting.validTargets(&reader_of, id, weapon);
}

pub const queued_triggers_max = reactions.queued_triggers_max;
pub const trigger_depth_max = notify_file.trigger_depth_max;

/// Whether two Units are within `distance` of each other on a view, as the Reader measures it.
pub fn unitsWithin(
    arena: std.mem.Allocator,
    seen: *const GameView,
    a: ids.UnitId,
    b: ids.UnitId,
    distance: i32,
) bool {
    var scratch: Scratch = .{ .arena = arena };
    const reader_of: Reader = .{ .view = seen, .arena = arena, .scratch = &scratch };
    return reader_of.unitWithin(a, b, distance);
}

/// The hash two views are compared by (replays, redaction, compaction).
pub fn viewHash(seen: GameView) u64 {
    return @import("view_hash.zig").hashView(seen);
}

/// What `command` does with a scratch of the caller's: for a test that fails its allocations.
pub fn commandUsing(
    s: *GameScenario,
    scratch: *std.heap.ArenaAllocator,
    player: ids.PlayerId,
    sent: Command,
) !game.StepResult {
    s.scratch.forget();
    return game.step(s.arena.allocator(), scratch, &s.state, player, sent);
}

/// The State as it stands, to compare with `expectUnchanged` once something failed.
pub fn snapshot(s: *const GameScenario) State {
    return s.state;
}

pub fn expectUnchanged(s: *const GameScenario, before: State) !void {
    try std.testing.expectEqualSlices(
        u8,
        std.mem.asBytes(&before),
        std.mem.asBytes(&s.state),
    );
}

/// A Ctx as the ability being resolved for `player` has one, over a fresh Exec.
pub fn ctx(s: *GameScenario, player: ids.PlayerId, ability: data.AbilityId) Ctx {
    const exec = s.freshExec();
    return .{
        .exec = exec,
        .reader = s.reader(),
        .player = player,
        .ability = ability,
        .resolving_floor = s.state.resolving.len,
    };
}

/// The Rejection a Ctx's code ended with, as `step` would answer it.
pub fn refusal(running: *const Ctx, result: Ctx.Error!void) !?Rejection {
    return use_file.run(running, result);
}

/// Arrival code for a test's own abilities and for Ctx-level tests of it.
pub fn deployAtIndicator(
    running: *Ctx,
    id: ids.UnitId,
    token: u16,
    path: command_file.LeaderPath,
) Ctx.Error!void {
    return arrival.deployAtIndicator(running, id, token, path);
}

pub fn denyEdge(running: *Ctx, player: ids.PlayerId, edge: player_file.EdgeRef) Ctx.Error!void {
    return arrival.denyEdge(running, player, edge);
}

pub fn otherThanOwnEdge(via: command_file.DeployVia) bool {
    return arrival.otherThanOwnEdge(via);
}

pub fn anotherDeployedThisRound(reader_of: *const Reader, arriving: ids.UnitId, tag: ?data.CombatTag) bool {
    return arrival.anotherDeployedThisRound(reader_of, arriving, tag);
}

/// The id the next token takes, and why one more would be refused.
pub fn nextTokenId(s: *const GameScenario) u16 {
    return tokens.nextId(&s.state.public);
}

pub fn tokenRefusal(s: *const GameScenario, added: u8) ?Rejection {
    return tokens.refusal(&s.state.public, added);
}

pub const tokens_max = tokens.tokens_max;

/// What `player` is shown of the game.
pub fn viewOf(s: *GameScenario, player: ?ids.PlayerId) !GameView {
    return game.view(s.arena.allocator(), &s.state, player);
}

/// What the handlers run below `step` emitted, as of the last of them.
pub fn emitted(s: *const GameScenario) []const Event {
    return if (s.exec) |exec| exec.events.items else &.{};
}

// Read

pub fn view(s: *const GameScenario) *const GameView {
    return &s.state.public;
}

pub fn unitOf(s: *const GameScenario, id: ids.UnitId) *const Unit {
    return s.state.public.findUnit(id).?;
}

pub fn reader(s: *GameScenario) Reader {
    s.scratch.arena = s.arena.allocator();
    return .{
        .view = &s.state.public,
        .arena = s.arena.allocator(),
        .scratch = &s.scratch,
        .lookup = s.state.lookup,
    };
}

/// Nothing half-resolved waits.
pub fn settled(s: *const GameScenario) bool {
    return s.state.resolving.len == 0;
}

pub fn resolvingCount(s: *const GameScenario) usize {
    return s.state.resolving.len;
}

/// How many forced dice faces are left.
pub fn forcedDiceLeft(s: *const GameScenario) usize {
    return s.state.forced_dice.len;
}

/// Where the dice stand: the same before and after means no roll was made.
pub fn prng(s: *const GameScenario) std.Random.Xoshiro256 {
    return s.state.prng;
}

const open_ground: Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn column(x: i32, y: i32) [2]Point {
    return .{ .{ .x = x, .y = y }, .{ .x = x, .y = y + 200 } };
}

test "units are numbered, wait in Reserves and deploy where placed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    try std.testing.expectEqual(1, marines);
    try std.testing.expectEqual(2, marauders);
    try std.testing.expect(!s.reader().onBattlefield(marines));

    try s.place(marines, &column(1000, 1000));
    try std.testing.expect(s.reader().onBattlefield(marines));
    try std.testing.expectEqual(1200, s.unitOf(marines).models[1].position.y);
}

test "commands go through step, with the Decision the test pushes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.seed(7);
    try s.phase(2, .assault);
    try s.decide(.{ .activation = .{ .player = 1 } });
    const early = try s.command(0, .pass);
    try std.testing.expectEqual(Rejection.not_your_decision, early.rejected);
    try s.forceDice(&.{ 6, 1 });
    try std.testing.expectEqual(2, s.forcedDiceLeft());
    const conceded = try s.command(0, .concede);
    try std.testing.expectEqual(1, conceded.accepted.len);
    try std.testing.expectEqual(2, s.view().round);
}

test "Reader: range is between any Models, and a Unit is within range of itself" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    const reserves = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(marauders, &column(2000, 1000));
    const reader_of = s.reader();
    // 10 inches between centres, less the two Base radii.
    try std.testing.expect(reader_of.unitWithin(marines, marauders, 1000));
    try std.testing.expect(!reader_of.unitWithin(marines, marauders, 800));
    try std.testing.expect(reader_of.unitWithin(marines, marines, 0));
    try std.testing.expect(!reader_of.unitWithin(marines, reserves, 8000));
    try std.testing.expect(!reader_of.unitWithin(reserves, reserves, 0));
}

test "Reader: a Unit is Engaged only with an enemy in Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const friends = try s.unit(0, .marine, 2, &.{});
    const marauders = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(friends, &column(1150, 1000));
    const reader_of = s.reader();
    try std.testing.expect(!reader_of.engaged(marines));
    try s.place(marauders, &column(850, 1000));
    try std.testing.expect(reader_of.engaged(marines));
    try std.testing.expect(reader_of.engaged(marauders));
    try std.testing.expect(!reader_of.engaged(friends));
}

test "Reader: within 4 inches of any Model, a HIDDEN Unit is seen at any of them" {
    const wall: []const Point = &.{
        .{ .x = 1130, .y = 800 },  .{ .x = 1170, .y = 800 },
        .{ .x = 1170, .y = 1200 }, .{ .x = 1130, .y = 1200 },
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{});
    const behind = try s.unit(1, .marauder, 1, &.{});
    const hidden = try s.unit(1, .marauder, 2, &.{});
    try s.place(marine, &.{.{ .x = 1000, .y = 1000 }});
    try s.place(behind, &.{.{ .x = 1300, .y = 1000 }});
    try std.testing.expect(!s.reader().unitVisible(marine, behind));
    // One Model behind the wall within 4 inches, one in the open about 5 inches away.
    try s.place(hidden, &.{ .{ .x = 1300, .y = 1000 }, .{ .x = 1000, .y = 1620 } });
    try s.apply(.{ .status_changed = .{ .unit = hidden, .status = .hidden, .on = true } });
    try std.testing.expect(s.reader().unitVisible(marine, hidden));
}

test "Reader: a HIDDEN Unit is Visible only within 4 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const near = try s.unit(1, .marauder, 2, &.{});
    const far = try s.unit(1, .marauder, 2, &.{});
    try s.place(marines, &column(1000, 1000));
    try s.place(near, &column(1000, 1600));
    try s.place(far, &column(2000, 1000));
    const reader_of = s.reader();
    const first: Event.ModelRef = .{ .unit = marines, .model = 0 };
    try std.testing.expect(reader_of.unitVisible(marines, far));
    try std.testing.expect(reader_of.modelVisible(first, far));
    try s.apply(.{ .status_changed = .{ .unit = near, .status = .hidden, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = far, .status = .hidden, .on = true } });
    try std.testing.expect(reader_of.unitVisible(marines, near));
    try std.testing.expect(!reader_of.unitVisible(marines, far));
    try std.testing.expect(!reader_of.modelVisible(first, far));
}

test "put deploys a Unit with a Model at each position" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &column(1000, 1000) });
    try std.testing.expectEqual(1, s.unitOf(marines).owner);
    try std.testing.expectEqual(2, s.unitOf(marines).models.len);
    try std.testing.expect(s.reader().onBattlefield(marines));
}

test "use is sent through step by the owner of the Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.activation(.movement, 1);
    // Not an ability the Marine has: refused, though sent by the right player.
    const sent = try s.use(.{ .unit = marines, .ability = .blink });
    try std.testing.expect(sent == .rejected);
    try std.testing.expect(sent.rejected != .not_your_decision);
}

test "a handler run below step keeps its events, and the lookup is the scenario's" {
    const Lookup = struct {
        fn flagging(id: data.AbilityId) abilities.Ability {
            return abilities.ability(id);
        }
    };
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&Lookup.flagging);
    try std.testing.expectEqual(&Lookup.flagging, s.reader().lookup);
    try std.testing.expectEqual(0, s.emitted().len);
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.destroy(marines, &.{0}, true);
    try std.testing.expect(s.emitted().len > 0);
    try std.testing.expect(!s.reader().onBattlefield(marines));
}

test "clearPending drops the Decisions and what waits on them" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.activation(.assault, 0);
    try std.testing.expect(s.view().decisions.len > 0);
    s.clearPending();
    try std.testing.expectEqual(0, s.view().decisions.len);
    try std.testing.expect(s.settled());
}

test "deal seats a hand, and deinit puts the token sizes back" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.deal(1, &.{.{ .card = .{ .faction = .terran_armed_forces } }});
    try std.testing.expectEqual(1, s.view().players[1].cards.len);
    s.sizeTokens(50);
}
