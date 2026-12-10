//! What `engine.wasm`'s exports do, kept here so it is testable natively; `wasm.zig` only
//! exports it. Each call reads one JSON input document and returns a result buffer: a
//! little-endian `u32` byte length, then that many bytes of JSON `WasmResult`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const ids = @import("ids.zig");
const game = @import("game.zig");
const query = @import("query.zig");
const scene = @import("query/scene.zig");
const Scratch = @import("query/Scratch.zig");
const Reader = @import("abilities/reader.zig").Reader;
const lists = @import("lists.zig");
const map_preview = @import("map_preview.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const geometry = @import("geometry.zig");
const RulesVersion = @import("rules_version.zig").RulesVersion;
const ActionKind = @import("action.zig").ActionKind;
const Event = @import("event.zig").Event;
const Command = @import("command.zig").Command;
const GameView = @import("game_view.zig").GameView;
const Token = @import("token.zig").Token;
const Trigger = @import("trigger.zig").Trigger;

/// Soft limit, bytes: the largest JSON input a call accepts. A full game view is a few tens of
/// kilobytes; larger input is refused with a `failure` result.
pub const input_len_max = 1 << 20;

const RunError = game.ApplyError || query.Error || map_preview.Error ||
    error{UnknownWeapon};

/// Bytes before the JSON in a result buffer: the JSON's length.
pub const result_header_len = 4;

pub const ApplyInput = struct {
    view: GameView,
    event: Event,
};

pub const LegalActionsInput = struct {
    view: GameView,
    unit: ids.UnitId,
};

pub const ValidateListInput = struct {
    list: lists.List,
    rules_version: RulesVersion,
    table_settings: lists.TableSettings,
};

/// What the builder has picked so far; no Faction Card is needed to price it.
pub const ListTotalsInput = struct {
    rules_version: RulesVersion,
    table_settings: lists.TableSettings,
    units: []const lists.ListUnit,
    tactical_cards: []const data.TacticalCardId,
    creep_card: ?data.CreepCardId,
};

/// A list's report with the engine's own words for each violation.
pub const ListCheck = struct {
    report: lists.ListReport,
    /// `messages[i]` is the message of `report.violations[i].rule`.
    messages: []const []const u8,
};

pub const MoveInput = struct {
    view: GameView,
    move: query.Move,
};

/// `checkFollowers`: a move, and where the Unit's other Models are put by hand.
pub const FollowersInput = struct {
    view: GameView,
    move: query.Move,
    /// One position per Follower, in Model order.
    followers: []const geometry.Point,
    /// Which way each Follower ends facing, beside `followers`; empty is the Leading Model's way.
    follower_facings: []const geometry.Facing = &.{},
};

/// `checkDeploy`: a Unit in Reserves and the spot its Leading Model would end on.
pub const DeployInput = struct {
    view: GameView,
    unit: ids.UnitId,
    to: geometry.Point,
};

pub const MoveReachInput = struct {
    view: GameView,
    reach: query.Reach,
};

/// Two Units: `visibleModels` asks what `a` sees of `b`.
pub const UnitPairInput = struct {
    view: GameView,
    a: ids.UnitId,
    b: ids.UnitId,
};

/// One Unit: `unitWeapons`, `chargeTargets` and `usableAbilities`.
pub const UnitInput = struct {
    view: GameView,
    unit: ids.UnitId,
};

/// `tokenBase`: the kind of token whose Base is asked.
pub const TokenBaseInput = struct {
    kind: Token.Kind,
};

pub const ValidTargetsInput = struct {
    view: GameView,
    unit: ids.UnitId,
    /// A slot of the Unit's loadout: the card's weapons, then those upgrades bring.
    weapon: u8,
};

pub const BlastCoverInput = struct {
    view: GameView,
    /// An ability's template centre; unused with `attack`.
    centre: ?geometry.Point = null,
    /// A Blast Template weapon's attack: the template is centred on its target Model.
    attack: ?Command.Attack = null,
};

pub const EligibleReactionsInput = struct {
    view: GameView,
    player: ids.PlayerId,
    trigger: Trigger,
};

pub const MarkerControlInput = struct {
    view: GameView,
    /// 0 is Mission Marker 1.
    marker: u8,
};

pub const AvailableSupplyInput = struct {
    view: GameView,
    player: ids.PlayerId,
};

pub const HashViewInput = struct {
    view: GameView,
};

/// A battlefield alone: `checkBattlefield` and `clearanceObstacles`.
pub const BattlefieldInput = struct {
    map: Battlefield,
};

/// Line of sight between two bases on a battlefield with no Units.
pub const LineOfSightInput = struct {
    map: Battlefield,
    a: geometry.Viewpoint,
    b: geometry.Viewpoint,
};

pub fn WasmResult(comptime T: type) type {
    return union(enum) {
        ok: T,
        failure: []const u8,
    };
}

/// Result buffer for `ApplyInput` JSON; the caller frees it with `gpa`.
pub fn applyJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, ApplyInput, GameView, applyInput, input_json);
}

/// Result buffer for `LegalActionsInput` JSON; the caller frees it with `gpa`.
pub fn legalActionsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, LegalActionsInput, []const ActionKind, legalActionsInput, input_json);
}

/// Result buffer for `ValidateListInput` JSON; the caller frees it with `gpa`.
pub fn validateListJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, ValidateListInput, ListCheck, validateListInput, input_json);
}

/// Result buffer for `ListTotalsInput` JSON; the caller frees it with `gpa`.
pub fn listTotalsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, ListTotalsInput, lists.Totals, listTotalsInput, input_json);
}

/// Result buffer for `TableSettings` JSON; the caller frees it with `gpa`.
pub fn tableLimitsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, lists.TableSettings, lists.TableLimits, tableLimitsInput, input_json);
}

/// Result buffer for `HashViewInput` JSON; the caller frees it with `gpa`.
pub fn supplyJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, HashViewInput, query.SupplyReport, supplyInput, input_json);
}

/// Result buffer for `MoveInput` JSON; the caller frees it with `gpa`.
pub fn checkMoveJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, MoveInput, query.MoveCheck, checkMoveInput, input_json);
}

fn checkMoveInput(arena: Allocator, input: MoveInput) RunError!query.MoveCheck {
    return query.checkMove(arena, &input.view, input.move);
}

/// Result buffer for `DeployInput` JSON; the caller frees it with `gpa`.
pub fn checkDeployJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, DeployInput, query.DeployCheck, checkDeployInput, input_json);
}

fn checkDeployInput(arena: Allocator, input: DeployInput) RunError!query.DeployCheck {
    return query.checkDeploy(arena, &input.view, input.unit, input.to);
}

/// Result buffer for `MoveInput` JSON; the caller frees it with `gpa`.
pub fn placeFollowersJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, MoveInput, []const query.Follower, placeFollowersInput, input_json);
}

/// Result buffer for `FollowersInput` JSON; the caller frees it with `gpa`.
pub fn checkFollowersJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, FollowersInput, query.FollowersCheck, checkFollowersInput, input_json);
}

fn checkFollowersInput(arena: Allocator, input: FollowersInput) RunError!query.FollowersCheck {
    const facings = input.follower_facings;
    return query.checkFollowers(arena, &input.view, input.move, input.followers, facings);
}

/// Result buffer for `MoveReachInput` JSON; the caller frees it with `gpa`.
pub fn moveReachJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, MoveReachInput, query.Shading, moveReachInput, input_json);
}

/// Result buffer for `UnitPairInput` JSON; the caller frees it with `gpa`.
pub fn visibleModelsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Seen = []const []const ids.ModelIndex;
    return call(gpa, UnitPairInput, Seen, visibleModelsInput, input_json);
}

/// Result buffer for `UnitPairInput` JSON; the caller frees it with `gpa`.
pub fn measureJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, UnitPairInput, query.Measure, measureInput, input_json);
}

/// Result buffer for `ValidTargetsInput` JSON; the caller frees it with `gpa`.
pub fn validTargetsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Options = []const query.TargetOption;
    return call(gpa, ValidTargetsInput, Options, validTargetsInput, input_json);
}

/// Result buffer for `BlastCoverInput` JSON; the caller frees it with `gpa`.
pub fn blastCoverJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, BlastCoverInput, query.BlastCover, blastCoverInput, input_json);
}

/// Result buffer for `UnitInput` JSON; the caller frees it with `gpa`.
pub fn unitWeaponsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, UnitInput, []const query.UnitWeapon, unitWeaponsInput, input_json);
}

/// Result buffer for `TokenBaseInput` JSON; the caller frees it with `gpa`.
pub fn tokenBaseJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, TokenBaseInput, ?geometry.Base, tokenBaseInput, input_json);
}

/// Result buffer for `UnitInput` JSON; the caller frees it with `gpa`.
pub fn chargeTargetsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, UnitInput, []const ids.UnitId, chargeTargetsInput, input_json);
}

/// Result buffer for `UnitInput` JSON; the caller frees it with `gpa`.
pub fn usableAbilitiesJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Options = []const query.AbilityOption;
    return call(gpa, UnitInput, Options, usableAbilitiesInput, input_json);
}

/// Result buffer for `EligibleReactionsInput` JSON; the caller frees it with `gpa`.
pub fn eligibleReactionsJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Options = []const query.AbilityOption;
    return call(gpa, EligibleReactionsInput, Options, eligibleReactionsInput, input_json);
}

/// Result buffer for `MarkerControlInput` JSON; the caller frees it with `gpa`.
pub fn markerControlJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, MarkerControlInput, query.Control, markerControlInput, input_json);
}

/// Result buffer for `AvailableSupplyInput` JSON; the caller frees it with `gpa`.
pub fn availableSupplyJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, AvailableSupplyInput, ?i32, availableSupplyInput, input_json);
}

/// Result buffer for `HashViewInput` JSON; the caller frees it with `gpa`.
pub fn hashViewJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, HashViewInput, []const u8, hashViewInput, input_json);
}

/// Result buffer for `BattlefieldInput` JSON; the caller frees it with `gpa`.
pub fn checkBattlefieldJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Check = map_preview.BattlefieldCheck;
    return call(gpa, BattlefieldInput, Check, checkBattlefieldInput, input_json);
}

/// Result buffer for `LineOfSightInput` JSON; the caller frees it with `gpa`.
pub fn lineOfSightJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    return call(gpa, LineOfSightInput, map_preview.LineOfSight, lineOfSightInput, input_json);
}

/// Result buffer for `BattlefieldInput` JSON; the caller frees it with `gpa`.
pub fn clearanceObstaclesJson(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
    const Found = map_preview.ClearanceObstacles;
    return call(gpa, BattlefieldInput, Found, clearanceObstaclesInput, input_json);
}

fn checkBattlefieldInput(
    arena: Allocator,
    input: BattlefieldInput,
) RunError!map_preview.BattlefieldCheck {
    _ = arena;
    return map_preview.checkBattlefield(&input.map);
}

fn lineOfSightInput(arena: Allocator, input: LineOfSightInput) RunError!map_preview.LineOfSight {
    return map_preview.lineOfSight(arena, &input.map, input.a, input.b);
}

fn clearanceObstaclesInput(
    arena: Allocator,
    input: BattlefieldInput,
) RunError!map_preview.ClearanceObstacles {
    return map_preview.clearanceObstacles(arena, &input.map);
}

fn validTargetsInput(
    arena: Allocator,
    input: ValidTargetsInput,
) RunError![]const query.TargetOption {
    return query.validTargets(arena, &input.view, input.unit, input.weapon);
}

fn blastCoverInput(arena: Allocator, input: BlastCoverInput) RunError!query.BlastCover {
    return query.blastCover(arena, &input.view, input.centre, input.attack);
}

fn unitWeaponsInput(arena: Allocator, input: UnitInput) RunError![]const query.UnitWeapon {
    return query.unitWeapons(arena, &input.view, input.unit);
}

fn tokenBaseInput(_: Allocator, input: TokenBaseInput) RunError!?geometry.Base {
    return query.tokenBase(input.kind);
}

fn chargeTargetsInput(arena: Allocator, input: UnitInput) RunError![]const ids.UnitId {
    return query.chargeTargets(arena, &input.view, input.unit);
}

fn usableAbilitiesInput(arena: Allocator, input: UnitInput) RunError![]const query.AbilityOption {
    return query.usableAbilities(arena, &input.view, input.unit);
}

fn eligibleReactionsInput(
    arena: Allocator,
    input: EligibleReactionsInput,
) RunError![]const query.AbilityOption {
    return query.eligibleReactions(arena, &input.view, input.player, input.trigger);
}

fn markerControlInput(arena: Allocator, input: MarkerControlInput) RunError!query.Control {
    return query.markerControl(arena, &input.view, input.marker);
}

fn availableSupplyInput(arena: Allocator, input: AvailableSupplyInput) RunError!?i32 {
    return query.availableSupply(arena, &input.view, input.player);
}

fn hashViewInput(arena: Allocator, input: HashViewInput) RunError![]const u8 {
    return query.hashView(arena, &input.view);
}

fn placeFollowersInput(arena: Allocator, input: MoveInput) RunError![]const query.Follower {
    return query.placeFollowers(arena, &input.view, input.move);
}

fn moveReachInput(arena: Allocator, input: MoveReachInput) RunError!query.Shading {
    return query.moveReach(arena, &input.view, input.reach);
}

fn visibleModelsInput(
    arena: Allocator,
    input: UnitPairInput,
) RunError![]const []const ids.ModelIndex {
    return query.visibleModels(arena, &input.view, input.a, input.b);
}

fn measureInput(arena: Allocator, input: UnitPairInput) RunError!query.Measure {
    return query.measure(arena, &input.view, input.a, input.b);
}

fn validateListInput(arena: Allocator, input: ValidateListInput) game.ApplyError!ListCheck {
    const report = try lists.validate(
        arena,
        input.list,
        input.rules_version,
        input.table_settings,
    );
    const messages = try arena.alloc([]const u8, report.violations.len);
    for (report.violations, messages) |violation, *text| text.* = violation.rule.message();
    return .{ .report = report, .messages = messages };
}

fn listTotalsInput(arena: Allocator, input: ListTotalsInput) game.ApplyError!lists.Totals {
    return lists.totals(arena, input.rules_version, .{
        .tactical_cards = input.tactical_cards,
        .creep_card = input.creep_card,
        .units = input.units,
    }, input.table_settings);
}

fn tableLimitsInput(_: Allocator, input: lists.TableSettings) RunError!lists.TableLimits {
    return lists.limitsOf(input);
}

fn supplyInput(arena: Allocator, input: HashViewInput) RunError!query.SupplyReport {
    return query.supplyReport(arena, &input.view);
}

fn applyInput(arena: Allocator, input: ApplyInput) game.ApplyError!GameView {
    var view = input.view;
    try game.apply(arena, &view, input.event);
    return view;
}

fn legalActionsInput(
    arena: Allocator,
    input: LegalActionsInput,
) RunError![]const ActionKind {
    // `legalActionsOf` expects a view that loads as a board; the one built to check it is kept.
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(&input.view);
    const reader: Reader = .{ .view = &input.view, .scratch = &scratch };
    const actions = query.legalActionsOf(&reader, input.unit);
    try scratch.check();
    return actions;
}

/// The one human message of a refused call.
fn message(err: RunError) []const u8 {
    return switch (err) {
        error.InvalidMap => "The battlefield is not valid.",
        error.TooManyUnits => "There are too many Units.",
        error.DuplicateUnit => "Two Units have the same id.",
        error.TooManyModels => "There are too many Models.",
        error.InvalidBase => "A Base size is not valid.",
        error.OutsideBattlefield => "That is outside the battlefield.",
        error.UnknownUnit => "There is no such Unit.",
        error.UnitNotOnBattlefield => "That Unit is not on the battlefield.",
        error.UnknownModel => "There is no such Model.",
        error.UnknownWeapon => "There is no such weapon.",
        error.UnitCannotMove => "That Unit cannot move.",
        error.DistanceTooLong => "That distance is too long to check.",
        error.TooManyWaypoints => "That move has too many waypoints.",
        error.InvalidChargeTarget => "A charge needs enemy Units on the battlefield.",
        error.TooComplex => "This move is too complex to check.",
        error.IllegalMove => "That move is not legal.",
        error.RoundOutOfRange => "There is no such round.",
        error.DecisionStackFull => "No more decisions can be pending.",
        error.DecisionStackEmpty => "No decision is pending.",
        error.UnitNotFound => "There is no such Unit.",
        error.ModelOutOfRange => "There is no such Model.",
        error.PlayerOutOfRange => "There is no such player.",
        error.MarkerOutOfRange => "There is no such Mission Marker.",
        error.CardOutOfRange => "There is no such card.",
        error.TerrainOutOfRange => "There is no such terrain.",
        error.TokenNotFound => "There is no such token.",
        error.TokensFull => "There is no room for another token.",
        error.EffectsFull => "That Unit cannot take another effect.",
        error.PathEmpty => "A move needs a path.",
        error.InvalidToken => "A token's size is not valid.",
        error.DuplicateToken => "Two tokens have the same id.",
        error.UnitDestroyed => "That Unit is destroyed.",
        error.InvalidEdge => "That is not a stretch of table edge.",
        error.EdgesFull => "No more table edge can be denied.",
        error.UnitIdReused => "That Unit id has been used.",
        error.TokenIdReused => "That token id has been used.",
        error.OutOfMemory => "The engine ran out of memory.",
    };
}

/// One arena per call: parse, run, then encode into a buffer from `gpa`.
fn call(
    gpa: Allocator,
    comptime Input: type,
    comptime Output: type,
    comptime run: fn (Allocator, Input) RunError!Output,
    input_json: []const u8,
) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const result: WasmResult(Output) = result: {
        if (input_json.len > input_len_max) {
            break :result .{ .failure = "Input is larger than the engine accepts." };
        }
        const parsed = std.json.parseFromSliceLeaky(Input, arena, input_json, .{});
        const input = parsed catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break :result .{ .failure = "The engine could not read that input." },
        };
        const output = run(arena, input) catch |err| break :result .{ .failure = message(err) };
        break :result .{ .ok = output };
    };
    return encode(gpa, result);
}

fn encode(gpa: Allocator, result: anytype) Allocator.Error![]u8 {
    var buffer: std.Io.Writer.Allocating = .init(gpa);
    errdefer buffer.deinit();
    const writer = &buffer.writer;
    // An allocating writer fails only when out of memory.
    writer.splatByteAll(0, result_header_len) catch return error.OutOfMemory;
    std.json.Stringify.value(result, .{}, writer) catch return error.OutOfMemory;
    const bytes = try buffer.toOwnedSlice();
    assert(bytes.len >= result_header_len);
    const json_len: u32 = @intCast(bytes.len - result_header_len);
    std.mem.writeInt(u32, bytes[0..result_header_len], json_len, .little);
    return bytes;
}

/// The exports of `engine.wasm` (see `wasm.zig`), appended to the generated `engine.d.ts`.
pub const typescript_exports =
    \\export type WasmResult<T> = { ok: T } | { failure: string };
    \\
    \\/**
    \\ * Exports of engine.wasm. Pointers and lengths are byte offsets and counts in `memory`.
    \\ * Every export but `alloc` and `free` takes a JSON input written into memory from
    \\ * `alloc` and returns a result buffer: a little-endian u32 length N, then N bytes of JSON
    \\ * `WasmResult`. Free it with `free(ptr, 4 + N)`. They return 0 when out of memory.
    \\ *
    \\ * Coordinates and lengths are in 1/100 inch, x right and y down; a Model is named by its
    \\ * index in its Unit's `models`. A refused query is a `failure` with a message to show.
    \\ * The queries see the terrain not in `removed_terrain`, only Units with `deployed` true and
    \\ * `destroyed` false, and BURROWED or SIEGE MODE in a Unit's Size.
    \\ */
    \\export interface EngineExports {
    \\  memory: WebAssembly.Memory;
    \\  /** Returns 0 when out of memory. */
    \\  alloc(len: number): number;
    \\  free(ptr: number, len: number): void;
    \\  /** JSON `ApplyInput` in, `WasmResult<GameView>` out. */
    \\  apply(ptr: number, len: number): number;
    \\  /** JSON `LegalActionsInput` in, `WasmResult<ActionKind[]>` out. */
    \\  legalActions(ptr: number, len: number): number;
    \\  /** JSON `ValidateListInput` in, `WasmResult<ListCheck>` out. */
    \\  validateList(ptr: number, len: number): number;
    \\  /** JSON `ListTotalsInput` in, `WasmResult<Totals>` out: what a pick costs. */
    \\  listTotals(ptr: number, len: number): number;
    \\  /** JSON `TableSettings` in, `WasmResult<TableLimits>` out. */
    \\  tableLimits(ptr: number, len: number): number;
    \\  /** JSON `HashViewInput` in, `WasmResult<SupplyReport>` out. */
    \\  supply(ptr: number, len: number): number;
    \\  /**
    \\   * Is this move of the Leading Model legal, and by which way. JSON `MoveInput` in,
    \\   * `WasmResult<MoveCheck>` out. `move.waypoints` (up to 32)
    \\   * null takes the shortest way, `move.distance` (at most 8192) null is the card's Speed,
    \\   * `move.charge_targets` empty is a Move, Run or Disengage. Not for a Deploy.
    \\   */
    \\  checkMove(ptr: number, len: number): number;
    \\  /**
    \\   * Is this spot within a Deploy's reach. JSON `DeployInput` in, `WasmResult<DeployCheck>`
    \\   * out.
    \\   * `from` is the best start over the player's Entry Edges, `length` the way from it (1/100
    \\   * inch, rounded down) and `reach` the Unit's Speed in Reserves. Walls are left to Confirm.
    \\   */
    \\  checkDeploy(ptr: number, len: number): number;
    \\  /**
    \\   * Where the rest of the Unit goes after a legal move: JSON `MoveInput` in,
    \\   * `WasmResult<Spot[]>` out. A Spot with `at` null has no legal place (a casualty).
    \\   */
    \\  placeFollowers(ptr: number, len: number): number;
    \\  /**
    \\   * Are these hand-placed Followers legal after a legal move (R-081): JSON `FollowersInput`
    \\   * in, `WasmResult<FollowersCheck>` out. `followers` holds one point per Follower.
    \\   */
    \\  checkFollowers(ptr: number, len: number): number;
    \\  /**
    \\   * The shading of a Move, Run or Disengage: JSON `MoveReachInput` in,
    \\   * `WasmResult<Shading>` out. `cells` holds `rows` rows of `columns` characters, '#' where
    \\   * the Leading Model's centre may end; cell (column, row) is centred on
    \\   * `first + step * (column, row)`. `reach.distance` is at most 3000, null the card's Speed.
    \\   */
    \\  moveReach(ptr: number, len: number): number;
    \\  /**
    \\   * Line of sight: JSON `UnitPairInput` in, `WasmResult<number[][]>` out. Entry i lists the
    \\   * Models of Unit `b` that Model i of Unit `a` sees. Range is not considered.
    \\   */
    \\  visibleModels(ptr: number, len: number): number;
    \\  /** Between two Units: JSON `UnitPairInput` in, `WasmResult<Measure>` out. */
    \\  measure(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `ValidTargetsInput` in, `WasmResult<TargetOption[]>` out: what the weapon may
    \\   * be aimed at without a spotter. None for a Flamer Template weapon.
    \\   */
    \\  validTargets(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `BlastCoverInput` in, `WasmResult<BlastCover>` out: the Models a Blast Template
    \\   * covers, for a weapon's `attack` (centred on its target Model) or an ability's `centre`.
    \\   */
    \\  blastCover(ptr: number, len: number): number;
    \\  /** JSON `UnitInput` in, `WasmResult<UnitWeapon[]>` out: weapons by loadout slot. */
    \\  unitWeapons(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `TokenBaseInput` in, `WasmResult<Base | null>` out: what a token of the kind is
    \\   * set as (a Force Wall is an oval); null while the data gives it no size.
    \\   */
    \\  tokenBase(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `UnitInput` in, `WasmResult<number[]>` out: the enemy Units a Charge may name.
    \\   * Distance is not considered.
    \\   */
    \\  chargeTargets(ptr: number, len: number): number;
    \\  /** JSON `UnitInput` in, `WasmResult<AbilityOption[]>` out. */
    \\  usableAbilities(ptr: number, len: number): number;
    \\  /** JSON `EligibleReactionsInput` in, `WasmResult<AbilityOption[]>` out. */
    \\  eligibleReactions(ptr: number, len: number): number;
    \\  /** JSON `MarkerControlInput` in, `WasmResult<Control>` out. */
    \\  markerControl(ptr: number, len: number): number;
    \\  /** JSON `AvailableSupplyInput` in, `WasmResult<number | null>` out. Null is unlimited. */
    \\  availableSupply(ptr: number, len: number): number;
    \\  /** JSON `HashViewInput` in, `WasmResult<string>` out: 16 hex digits. */
    \\  hashView(ptr: number, len: number): number;
    \\  /** The load check. JSON `BattlefieldInput` in, `WasmResult<BattlefieldCheck>` out. */
    \\  checkBattlefield(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `LineOfSightInput` in, `WasmResult<LineOfSight>` out. A base of radius 1 is a
    \\   * point.
    \\   */
    \\  lineOfSight(ptr: number, len: number): number;
    \\  /**
    \\   * JSON `BattlefieldInput` in, `WasmResult<ClearanceObstacles>` out: Gap Clearance of 1"
    \\   * (small) and 3" (large) as closure segments.
    \\   */
    \\  clearanceObstacles(ptr: number, len: number): number;
    \\}
    \\
;

const test_view_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":false,"models":[]}],
    \\"decisions":[]}
;

const unreadable = "{\"failure\":\"The engine could not read that input.\"}";

fn expectResult(expected_json: []const u8, buffer: []const u8) !void {
    const json_len = std.mem.readInt(u32, buffer[0..result_header_len], .little);
    try std.testing.expectEqual(buffer.len - result_header_len, json_len);
    try std.testing.expectEqualStrings(expected_json, buffer[result_header_len..]);
}

test "applyJson returns the applied view" {
    const gpa = std.testing.allocator;
    const input = "{\"view\":" ++ test_view_json ++
        ",\"event\":{\"decision_pushed\":{\"activation\":{\"player\":1}}}}";
    const buffer = try applyJson(gpa, input);
    defer gpa.free(buffer);
    try std.testing.expect(std.mem.indexOf(u8, buffer, "\"decisions\":[{\"activation\"") != null);
}

test "applyJson turns refused events and bad JSON into failures" {
    const gpa = std.testing.allocator;
    const resolve = "{\"view\":" ++ test_view_json ++ ",\"event\":{\"decision_resolved\":{}}}";
    const refused = try applyJson(gpa, resolve);
    defer gpa.free(refused);
    try expectResult("{\"failure\":\"No decision is pending.\"}", refused);
    const malformed = try applyJson(gpa, "{\"view\":3}");
    defer gpa.free(malformed);
    try expectResult(unreadable, malformed);
}

test "legalActionsJson accepts input up to input_len_max bytes" {
    const gpa = std.testing.allocator;
    const input = try gpa.alloc(u8, input_len_max + 1);
    defer gpa.free(input);
    const json = "{\"view\":" ++ test_view_json ++ ",\"unit\":1}";
    @memset(input, ' ');
    @memcpy(input[0..json.len], json);

    const at_limit = try legalActionsJson(gpa, input[0..input_len_max]);
    defer gpa.free(at_limit);
    try expectResult("{\"ok\":[]}", at_limit);
    const over_limit = try legalActionsJson(gpa, input);
    defer gpa.free(over_limit);
    try expectResult("{\"failure\":\"Input is larger than the engine accepts.\"}", over_limit);
}

test "validateListJson reports on a list, and fails on an unknown card" {
    const gpa = std.testing.allocator;
    const input =
        \\{"list":{"faction_card":"terran_armed_forces",
        \\"units":[{"profile":"marine","models":6}],
        \\"mission_cards":["supply_drop","frontlines"],
        \\"deployment_cards":["typhoon","gauntlet"]},
        \\"rules_version":"v2026_12","table_settings":{"scale":"standard"}}
    ;
    const legal = try validateListJson(gpa, input);
    defer gpa.free(legal);
    const prefix = "{\"ok\":{\"report\":{\"violations\":[],\"minerals_spent\":170,";
    try std.testing.expect(std.mem.startsWith(u8, legal[result_header_len..], prefix));
    const unknown = try validateListJson(gpa, "{\"list\":{\"faction_card\":\"xel_naga\"}}");
    defer gpa.free(unknown);
    try expectResult(unreadable, unknown);
}

test "validateListJson gives each violation its message, in order" {
    const gpa = std.testing.allocator;
    const input =
        \\{"list":{"faction_card":"terran_armed_forces","tactical_cards":[],"creep_card":null,
        \\"units":[],"mission_cards":[],"deployment_cards":[]},
        \\"rules_version":"v2026_12","table_settings":{"scale":"standard"}}
    ;
    const buffer = try validateListJson(gpa, input);
    defer gpa.free(buffer);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const Result = struct { ok: ListCheck };
    const parsed = try std.json.parseFromSliceLeaky(
        Result,
        arena_state.allocator(),
        buffer[result_header_len..],
        .{ .ignore_unknown_fields = true },
    );
    const check = parsed.ok;
    try std.testing.expect(check.report.violations.len > 0);
    try std.testing.expectEqual(check.report.violations.len, check.messages.len);
    for (check.report.violations, check.messages) |violation, text| {
        try std.testing.expectEqualStrings(violation.rule.message(), text);
    }
}

test "listTotalsJson prices the rulebook example with no Faction Card" {
    const gpa = std.testing.allocator;
    const input =
        \\{"rules_version":"v2026_12","table_settings":{"scale":"standard"},
        \\"tactical_cards":["barracks","barracks_proxy","factory","orbital_command","academy",
        \\"engineering_bay"],"creep_card":null,
        \\"units":[{"profile":"marine","models":9,"upgrades":[]},
        \\{"profile":"marine","models":9,"upgrades":[]},
        \\{"profile":"marine","models":6,"upgrades":[]},
        \\{"profile":"marauder","models":4,"upgrades":[]},
        \\{"profile":"marauder","models":2,"upgrades":[]},
        \\{"profile":"jim_raynor","models":1,"upgrades":[]},
        \\{"profile":"medic","models":3,"upgrades":[]},
        \\{"profile":"medic","models":3,"upgrades":[]},
        \\{"profile":"goliath","models":1,"upgrades":[]}]}
    ;
    const buffer = try listTotalsJson(gpa, input);
    defer gpa.free(buffer);
    const prefix = "{\"ok\":{\"minerals_spent\":1760,\"minerals_max\":2000,\"gas_spent\":195," ++
        "\"gas_max\":200,\"supply\":13,\"units\":[";
    try std.testing.expect(std.mem.startsWith(u8, buffer[result_header_len..], prefix));
    const unknown = try listTotalsJson(gpa, "{\"rules_version\":\"v2026_12\"}");
    defer gpa.free(unknown);
    try expectResult(unreadable, unknown);
}

test "tableLimitsJson: a scale and Custom" {
    const gpa = std.testing.allocator;
    const scale = try tableLimitsJson(gpa, "{\"scale\":\"skirmish\"}");
    defer gpa.free(scale);
    try expectResult("{\"ok\":{\"minerals_max\":1000,\"gas_max\":100}}", scale);
    const custom = try tableLimitsJson(gpa, "{\"custom\":{\"minerals_max\":3000,\"gas_max\":40}}");
    defer gpa.free(custom);
    try expectResult("{\"ok\":{\"minerals_max\":3000,\"gas_max\":40}}", custom);
}

test "tokenBaseJson: a Force Wall is the 100 x 40 mm oval" {
    const gpa = std.testing.allocator;
    const wall = try tokenBaseJson(gpa, "{\"kind\":\"force_wall\"}");
    defer gpa.free(wall);
    try expectResult("{\"ok\":{\"oval\":{\"radius\":79,\"half_spine\":118}}}", wall);
    const field = try tokenBaseJson(gpa, "{\"kind\":\"force_field\"}");
    defer gpa.free(field);
    try expectResult("{\"ok\":{\"circle\":{\"radius\":157}}}", field);
}

test "supplyJson: R-086 and Units in Reserves" {
    const gpa = std.testing.allocator;
    // Player 0: a Medic with Advanced Medic Facilities (takes 0 from the Pool) and a Medic in
    // Reserves. Player 1: a Medic that takes its Current Supply Value, 1.
    const input =
        \\{"view":{"rules_version":"v2026_12","round":1,"phase":"movement","mission":"frontlines",
        \\"map":{"width":4400,"height":3000,"terrain":[]},
        \\"units":[
        \\{"id":1,"owner":0,"profile":"medic","deployed":true,
        \\"upgrades":["advanced_medic_facilities"],"models":[
        \\{"position":{"x":1000,"y":500},"base":{"circle":{"radius":63}},"damage":0},
        \\{"position":{"x":1000,"y":700},"base":{"circle":{"radius":63}},"damage":0},
        \\{"position":{"x":1000,"y":900},"base":{"circle":{"radius":63}},"damage":0}]},
        \\{"id":2,"owner":0,"profile":"medic","deployed":false,"models":[],
        \\"model_count_starting":3},
        \\{"id":3,"owner":1,"profile":"medic","deployed":true,"models":[
        \\{"position":{"x":3000,"y":500},"base":{"circle":{"radius":63}},"damage":0},
        \\{"position":{"x":3000,"y":700},"base":{"circle":{"radius":63}},"damage":0},
        \\{"position":{"x":3000,"y":900},"base":{"circle":{"radius":63}},"damage":0}]}],
        \\"decisions":[]}}
    ;
    const buffer = try supplyJson(gpa, input);
    defer gpa.free(buffer);
    try expectResult(
        "{\"ok\":{\"pool\":6,\"players\":[{\"fielded\":0,\"available\":6}," ++
            "{\"fielded\":1,\"available\":5}]," ++
            "\"units\":[{\"unit\":1,\"current\":1},{\"unit\":2,\"current\":1}," ++
            "{\"unit\":3,\"current\":1}]}}",
        buffer,
    );
}

test "checkBattlefieldJson passes an empty battlefield and refuses unknown fields" {
    const gpa = std.testing.allocator;
    const map = "{\"width\":5400,\"height\":3600,\"terrain\":[]";
    const passed = try checkBattlefieldJson(gpa, "{\"map\":" ++ map ++ "}}");
    defer gpa.free(passed);
    try expectResult("{\"ok\":{\"problem\":null}}", passed);
    const with_art = try checkBattlefieldJson(gpa, "{\"map\":" ++ map ++ ",\"art\":1}}");
    defer gpa.free(with_art);
    try expectResult(unreadable, with_art);
}

test "lineOfSightJson and clearanceObstaclesJson answer on an empty battlefield" {
    const gpa = std.testing.allocator;
    const map = "{\"width\":5400,\"height\":3600,\"terrain\":[]}";
    const base = "{\"circle\":{\"centre\":{\"x\":500,\"y\":500},\"radius\":63}," ++
        "\"size\":1,\"flying\":false,\"footing\":null}";
    const input = "{\"map\":" ++ map ++ ",\"a\":" ++ base ++ ",\"b\":" ++ base ++ "}";
    const sight = try lineOfSightJson(gpa, input);
    defer gpa.free(sight);
    const visible = "{\"ok\":{\"visible\":true";
    try std.testing.expect(std.mem.startsWith(u8, sight[result_header_len..], visible));
    const clearance = try clearanceObstaclesJson(gpa, "{\"map\":" ++ map ++ "}");
    defer gpa.free(clearance);
    const prefix = "{\"ok\":{\"walls\":[],\"small\":{\"gap_width\":100";
    try std.testing.expect(std.mem.startsWith(u8, clearance[result_header_len..], prefix));
}

test "EngineExports lists exactly the export fns of wasm.zig" {
    const wasm_source = @embedFile("wasm.zig");
    const marker = "interface EngineExports";
    const interface_start = std.mem.indexOf(u8, typescript_exports, marker) orelse
        return error.InterfaceMissing;
    const interface = typescript_exports[interface_start..];

    var exported: u32 = 0;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, wasm_source, from, "export fn ")) |at| {
        const name_start = at + "export fn ".len;
        const name_end = std.mem.indexOfScalarPos(u8, wasm_source, name_start, '(').?;
        const needle = try std.fmt.allocPrint(
            std.testing.allocator,
            "\n  {s}(",
            .{wasm_source[name_start..name_end]},
        );
        defer std.testing.allocator.free(needle);
        std.testing.expect(std.mem.indexOf(u8, interface, needle) != null) catch |err| {
            std.debug.print("wasm.zig exports {s}, EngineExports lacks it\n", .{needle[3..]});
            return err;
        };
        exported += 1;
        from = name_end;
    }

    var declared: u32 = 0;
    var lines = std.mem.splitScalar(u8, interface, '\n');
    while (lines.next()) |line| {
        const is_method = std.mem.startsWith(u8, line, "  ") and
            std.mem.indexOfScalar(u8, line, '(') != null and line[2] != ' ' and line[2] != '/';
        if (is_method) declared += 1;
    }
    try std.testing.expectEqual(exported, declared);
}
