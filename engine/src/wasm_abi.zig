//! What `engine.wasm`'s exports do, kept here so it is testable natively; `wasm.zig` only
//! exports it. Each query reads one JSON input document and returns a result buffer: a
//! little-endian `u32` byte length, then that many bytes of JSON `WasmResult`.
//!
//! `queries` is the one list of them: `wasm.zig` exports each entry, and `typescript_exports`
//! declares each. An export's input names its view by a `ViewStore` handle (`setViewJson`), so
//! the view is sent and parsed once; `queryJson` takes the view inline instead, for tests.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const ids = @import("ids.zig");
const game = @import("game.zig");
const query = @import("query.zig");
const Scratch = @import("query/Scratch.zig");
const preview = @import("query/preview.zig");
const sight = @import("query/sight.zig");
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

pub const ViewStore = @import("query/ViewStore.zig");

/// Soft limit, bytes: the largest JSON input a call accepts. A full game view is a few tens of
/// kilobytes; larger input is refused with a `failure` result.
pub const input_len_max = 1 << 20;

const RunError = game.ApplyError || query.Error || map_preview.Error ||
    error{ UnknownWeapon, UnknownView, NoCasualtiesAsked, IllegalPick };

/// Bytes before the JSON in a result buffer: the JSON's length.
pub const result_header_len = 4;

/// `applyEvents`: the server's events, applied in order.
pub const ApplyInput = struct {
    view: GameView,
    events: []const Event,
};

/// The view after `applyEvents`, and its State hash: 16 hex digits.
pub const Applied = struct {
    view: GameView,
    hash: []const u8,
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
    virus_card: ?data.VirusCardId,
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

/// `previewMove`: a move, and the Models the player put down by hand.
pub const PreviewMoveInput = struct {
    view: GameView,
    move: query.Move,
    placed: []const preview.HandPlaced,
    /// A Unit in Reserves about to Deploy (`move.unit`): its Leading Model's way is judged as
    /// that Deploy; null for a Unit on the battlefield.
    deploy: ?query.Deploying = null,
};

/// `checkDeploy`: a Unit in Reserves, the spot its Leading Model would end on, and the way.
pub const DeployInput = struct {
    view: GameView,
    unit: ids.UnitId,
    to: geometry.Point,
    via: @import("command.zig").DeployVia = .entry_edge,
    /// The Leading Model's facing, for a Faction Indicator spot; null: as it stands.
    facing: ?geometry.Facing = null,
};

pub const MoveReachInput = struct {
    view: GameView,
    reach: query.Reach,
};

/// `followerReach`: a move, the Models put down, and the Follower asked about.
pub const FollowerReachInput = struct {
    view: GameView,
    move: query.Move,
    placed: []const preview.HandPlaced,
    model: ids.ModelIndex,
    /// As `PreviewMoveInput.deploy`.
    deploy: ?query.Deploying = null,
};

/// `deployReach`: a Unit in Reserves and the way it comes in.
pub const DeployReachInput = struct {
    view: GameView,
    reach: query.DeployReach,
};

/// `pointTargets`: an ability aimed at a point.
pub const PointTargetsInput = struct {
    view: GameView,
    aim: query.PointAim,
};

/// `abilityDue`: an ability being aimed, and the discounts it names.
pub const AbilityDueInput = struct {
    view: GameView,
    aim: query.PointAim,
    discounts: []const @import("command.zig").Discount = &.{},
};

/// Two Units: `visibleModels` asks what `a` sees of `b`.
pub const UnitPairInput = struct {
    view: GameView,
    a: ids.UnitId,
    b: ids.UnitId,
};

/// One Unit: `unitWeapons`, `usableAbilities`, `deployWays` and
/// `visibleModelsAll`.
pub const UnitInput = struct {
    view: GameView,
    unit: ids.UnitId,
};

pub const ChargeOptionsInput = struct {
    view: GameView,
    unit: ids.UnitId,
    /// The targets picked so far, in order.
    targets: []const ids.UnitId,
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

pub const CasualtyChoicesInput = struct {
    view: GameView,
    picked: []const ids.ModelIndex,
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
        /// A failure the board has no room for: the web switches on this, not on the words.
        board_full: []const u8,
    };
}

/// Every query `engine.wasm` exports, by export name. `run` takes the arena (or not), then the
/// whole `Input` or its fields in order; a `*const T` parameter takes the field's address. Its
/// result is the query's output. `doc` is the export's comment in `EngineExports`.
pub const queries = .{
    .{ .name = "applyEvents", .Input = ApplyInput, .run = applyEvents, .doc =
    \\JSON `ApplyInput` in, `WasmResult<{ view: GameView; hash: string }>` out: the events
    \\applied in order, and the State hash of the view after them. Fails at the first refused one.
    },
    .{ .name = "legalActions", .Input = LegalActionsInput, .run = legalActions, .doc =
    \\JSON `LegalActionsInput` in, `WasmResult<ActionKind[]>` out.
    },
    .{ .name = "validateList", .Input = ValidateListInput, .run = validateList, .doc =
    \\JSON `ValidateListInput` in, `WasmResult<ListCheck>` out.
    },
    .{ .name = "listTotals", .Input = ListTotalsInput, .run = listTotals, .doc =
    \\JSON `ListTotalsInput` in, `WasmResult<Totals>` out: what a pick costs.
    },
    .{ .name = "tableLimits", .Input = lists.TableSettings, .run = lists.limitsOf, .doc =
    \\JSON `TableSettings` in, `WasmResult<TableLimits>` out.
    },
    .{ .name = "supply", .Input = HashViewInput, .run = query.supplyReport, .doc =
    \\JSON `HashViewInput` in, `WasmResult<SupplyReport>` out.
    },
    .{ .name = "checkMove", .Input = MoveInput, .run = query.checkMove, .doc =
    \\Is this move of the Leading Model legal, and by which way. JSON `MoveInput` in,
    \\`WasmResult<MoveCheck>` out. `move.waypoints` (up to 32)
    \\null takes the shortest way, `move.distance` (at most 8192) null is the card's Speed,
    \\`move.kind` the Action judged (a Disengage that stays may fail). Not for a Deploy.
    },
    .{ .name = "checkDeploy", .Input = DeployInput, .run = query.checkDeploy, .doc =
    \\Is this spot within a Deploy's reach, or range. JSON `DeployInput` in,
    \\`WasmResult<DeployCheck>` out.
    \\`from` is the best start over the way's edges or Unit, `length` the way from it (1/100
    \\inch, rounded down) and `reach` the Unit's Speed in Reserves. A `placed` way has no `from`
    \\and `reach` is its PLACE distance. Walls are left to Confirm. `edges` are the edges the
    \\way comes over, `starts` where a Base of `radius` touches each from outside. `via` and
    \\`to` are what the command sends; a spot out of reach or range comes back pulled into it
    \\where that leaves the Base on the battlefield.
    },
    .{ .name = "deployWays", .Input = UnitInput, .run = query.deployWays, .doc =
    \\Every way a Unit in Reserves may Deploy now: JSON `UnitInput` in,
    \\`WasmResult<DeployWay[]>` out. `ability` is null for the player's own Entry Edge.
    },
    .{ .name = "placeFollowers", .Input = MoveInput, .run = query.placeFollowers, .doc =
    \\Where the rest of the Unit goes after a legal move: JSON `MoveInput` in,
    \\`WasmResult<Spot[]>` out. A Spot with `at` null has no legal place (a casualty).
    },
    .{ .name = "checkFollowers", .Input = FollowersInput, .run = query.checkFollowers, .doc =
    \\Are these hand-placed Followers legal after a legal move (R-081): JSON `FollowersInput`
    \\in, `WasmResult<FollowersCheck>` out. `followers` holds one point per Follower. After a
    \\Charge, a Follower that a spot nearer a target is free for (Base-to-Base, then Engagement
    \\Range, R-218) is named in `out_of_priority`, with problem `charge_priority`.
    },
    .{ .name = "previewMove", .Input = PreviewMoveInput, .run = preview.previewMove, .doc =
    \\`checkMove`, `placeFollowers` and `checkFollowers` in one call: JSON
    \\`{ view, move, placed: { model, at }[] }` in, `WasmResult<{ check: MoveCheck;
    \\spots: Spot[]; followers_check: FollowersCheck | null; reach: number | null;
    \\snapped: Point | null }>` out. An illegal `move.to` is snapped to the nearest legal end
    \\(not with waypoints): `snapped` is it, and the rest is of the move there. With
    \\`move.ability` a SUMMON, MORPH or card-set Unit, or an answer's ability (Deep Tunnel,
    \\Psionic Transfer, Surprise!), `move.unit` is the acting Unit (for an answer, the Unit that
    \\owns it) and `move.leader` is a Model of the Unit that arrives or is set: `spots` are its
    \\Followers.
    \\`spots` is empty unless the move is legal; `followers_check` is null unless `placed` is not
    \\empty and covers every Spot with no place; `reach` is the most the move may go.
    \\With `deploy` ({ via, from }) the Unit is in Reserves and `move` is its Leading Model's
    \\Deploy end: judged as Confirm judges a Deploy (not snapped; `reach` is the Speed in
    \\Reserves or a PLACE's distance). With no room for the others every Spot has no place.
    },
    .{ .name = "autoCoherency", .Input = PreviewMoveInput, .run = preview.autoCoherency, .doc =
    \\Every Follower In Coherency after a legal move (#79): JSON `PreviewMoveInput` in,
    \\`WasmResult<AutoCoherency>` out. A Model of `placed` (send every Follower where it is now)
    \\that may stand there and is In Coherency stays; the others are set around those.
    \\`in_coherency` is false when some Follower has no spot, or none In Coherency; a Deploy
    \\(`deploy`, as for `previewMove`) with no room for them gives `in_coherency` false and every
    \\Spot with no place.
    },
    .{ .name = "moveReach", .Input = MoveReachInput, .run = query.moveReach, .doc =
    \\The shading of a Move, Run or Disengage: JSON `MoveReachInput` in,
    \\`WasmResult<Shading>` out. `cells` holds `rows` rows of `columns` characters, '#' where
    \\the Leading Model's centre may end; cell (column, row) is centred on
    \\`first + step * (column, row)`. `reach.distance` is at most 3000, null the card's Speed.
    \\`reach.leader` null marks where any Model of the Unit, leading, may end.
    \\`reach.charge_targets` (a Charge's declared targets) shades only where the Leading Model
    \\ends Engaged with each of them, and only where it touches one when a cell does (R-218).
    \\`reach.ability` shades an ability's path (a move, a PLACE, a SUMMON, a MORPH or a card-set
    \\Unit, whose Base is `base`) by its own rule; for an answer's ability (Deep Tunnel, Psionic
    \\Transfer, Surprise!) `reach.unit` is the Unit that owns it, and the shading is where the
    \\Unit it sets may put its Leading Model: a cell is '#' only where Confirm accepts it, or,
    \\for a thin ring or a token's one point, a cell a step from it.
    },
    .{ .name = "followerReach", .Input = FollowerReachInput, .run = query.followerReach, .doc =
    \\Where a Follower may be set In Coherency range after a legal move: JSON
    \\`FollowerReachInput` in, `WasmResult<Shading>` out. '#' where `model`'s centre may go,
    \\clear of the Leading Model's end and the other Models of `placed`, and joined to the
    \\Leading Model by Coherency Links, through `placed` and the spots the engine sets for the
    \\rest. After a Charge (`move.kind` charge, with `charge_targets`) only the best spots are
    \\shaded (R-218): Base-to-Base with a target, else within Engagement Range of one, else any,
    \\judging the whole Unit In Coherency.
    \\`deploy` as for `previewMove`.
    },
    .{ .name = "deployReach", .Input = DeployReachInput, .run = query.deployReach, .doc =
    \\Where a Unit in Reserves may Deploy its Leading Model: JSON `DeployReachInput` in,
    \\`WasmResult<Shading>` out. '#' where `reach.via` lets the Leading Model's centre end and
    \\Confirm accepts it: within Speed over the edges, outside the enemy's Zones of Influence,
    \\clear of Models and walls; within a PLACE's range; a ring of Base contact one cell wide.
    \\Send the spot to `checkDeploy` for the `from` and `to` of the command.
    },
    .{ .name = "pointTargets", .Input = PointTargetsInput, .run = query.pointTargets, .doc =
    \\Where an ability aimed at a point may be aimed: JSON `PointTargetsInput` in,
    \\`WasmResult<Shading>` out, over the whole battlefield. '#' where the ability accepts
    \\`aim.targets` and that point; an ability that takes several shades only the last.
    },
    .{ .name = "abilityTargets", .Input = PointTargetsInput, .run = query.abilityTargets, .doc =
    \\The Units an ability may target next: JSON `PointTargetsInput` in, `WasmResult<number[]>`
    \\out, after `aim.targets`. Empty for an ability not aimed at a Unit.
    },
    .{ .name = "abilityDue", .Input = AbilityDueInput, .run = query.abilityDue, .doc =
    \\What the cards must still pay: JSON `AbilityDueInput` in, `WasmResult<number | null>`
    \\out; null when the player chooses the amount or the use is refused.
    },
    .{ .name = "freeEdges", .Input = AvailableSupplyInput, .run = query.freeEdges, .doc =
    \\JSON `AvailableSupplyInput` in, `WasmResult<FreeEdge[]>` out: the stretches of table
    \\edge that are no Entry Edge and not denied to `player`.
    },
    .{
        .name = "casualtyChoices",
        .Input = CasualtyChoicesInput,
        .run = query.casualtyChoices,
        .doc =
        \\JSON `CasualtyChoicesInput` in, `WasmResult<CasualtyChoices>` out, under a casualties
        \\Decision: `picked` with every forced pick after it, and what may be picked next.
        ,
    },
    .{ .name = "visibleModels", .Input = UnitPairInput, .run = query.visibleModels, .doc =
    \\Line of sight: JSON `UnitPairInput` in, `WasmResult<number[][]>` out. Entry i lists the
    \\Models of Unit `b` that Model i of Unit `a` sees. Range is not considered.
    },
    .{ .name = "visibleModelsAll", .Input = UnitInput, .run = sight.visibleModelsAll, .doc =
    \\`visibleModels` from `unit` to every other Unit on the battlefield: JSON `UnitInput` in,
    \\`WasmResult<{ unit: number; seen: number[][] }[]>` out, in view order.
    },
    .{ .name = "measure", .Input = UnitPairInput, .run = query.measure, .doc =
    \\Between two Units: JSON `UnitPairInput` in, `WasmResult<Measure>` out.
    },
    .{ .name = "validTargets", .Input = ValidTargetsInput, .run = query.validTargets, .doc =
    \\JSON `ValidTargetsInput` in, `WasmResult<TargetOption[]>` out: what the weapon may
    \\be aimed at without a spotter. None for a Flamer Template weapon.
    },
    .{ .name = "blastCover", .Input = BlastCoverInput, .run = query.blastCover, .doc =
    \\JSON `BlastCoverInput` in, `WasmResult<BlastCover>` out: the Models a Blast Template
    \\covers, for a weapon's `attack` (centred on its target Model) or an ability's `centre`.
    },
    .{ .name = "unitWeapons", .Input = UnitInput, .run = query.unitWeapons, .doc =
    \\JSON `UnitInput` in, `WasmResult<UnitWeapon[]>` out: weapons by loadout slot.
    },
    .{ .name = "tokenBase", .Input = TokenBaseInput, .run = query.tokenBase, .doc =
    \\JSON `TokenBaseInput` in, `WasmResult<Base | null>` out: what a token of the kind is
    \\set as (a Force Wall is an oval); null while the data gives it no size.
    },
    .{ .name = "chargeOptions", .Input = ChargeOptionsInput, .run = query.chargeOptions, .doc =
    \\JSON `ChargeOptionsInput` in, `WasmResult<ChargeOption[]>` out: the enemy Units a
    \\Charge may name, with the roll each Model needs to lead into each and the chosen ones.
    },
    .{ .name = "usableAbilities", .Input = UnitInput, .run = query.usableAbilities, .doc =
    \\JSON `UnitInput` in, `WasmResult<AbilityOption[]>` out.
    },
    .{
        .name = "eligibleReactions",
        .Input = EligibleReactionsInput,
        .run = query.eligibleReactions,
        .doc = "JSON `EligibleReactionsInput` in, `WasmResult<AbilityOption[]>` out.",
    },
    .{ .name = "triggerNamed", .Input = Trigger, .run = query.triggerNamed, .doc =
    \\JSON `Trigger` in, `WasmResult<number[]>` out: the Units the Trigger names, each once.
    },
    .{ .name = "markerControl", .Input = MarkerControlInput, .run = query.markerControl, .doc =
    \\JSON `MarkerControlInput` in, `WasmResult<Control>` out.
    },
    .{
        .name = "availableSupply",
        .Input = AvailableSupplyInput,
        .run = query.availableSupply,
        .doc =
        \\JSON `AvailableSupplyInput` in, `WasmResult<number | null>` out. Null is unlimited.
        ,
    },
    .{ .name = "hashView", .Input = HashViewInput, .run = query.hashView, .doc =
    \\JSON `HashViewInput` in, `WasmResult<string>` out: 16 hex digits.
    },
    .{
        .name = "checkBattlefield",
        .Input = BattlefieldInput,
        .run = map_preview.checkBattlefield,
        .doc = "The load check. JSON `BattlefieldInput` in, `WasmResult<BattlefieldCheck>` out.",
    },
    .{ .name = "lineOfSight", .Input = LineOfSightInput, .run = map_preview.lineOfSight, .doc =
    \\JSON `LineOfSightInput` in, `WasmResult<LineOfSight>` out. A base of radius 1 is a
    \\point.
    },
    .{
        .name = "clearanceObstacles",
        .Input = BattlefieldInput,
        .run = map_preview.clearanceObstacles,
        .doc =
        \\JSON `BattlefieldInput` in, `WasmResult<ClearanceObstacles>` out: Gap Clearance of 1"
        \\(small) and 3" (large) as closure segments.
        ,
    },
};

/// Result buffer of the export `entry` (one of `queries`); the caller frees it with
/// `gpa`. The input's `view`, if it has one, is a handle into `store`.
pub fn exportJson(
    comptime entry: anytype,
    gpa: Allocator,
    store: *const ViewStore,
    input_json: []const u8,
) Allocator.Error![]u8 {
    return call(gpa, entry, store, input_json);
}

/// The query `name` over JSON with the view inline, to a result buffer the caller frees with
/// `gpa`. For tests: the browser sends a handle (`exportJson`).
pub fn queryJson(comptime name: []const u8) JsonCall {
    inline for (queries) |entry| {
        if (comptime std.mem.eql(u8, entry.name, name)) return struct {
            fn json(gpa: Allocator, input_json: []const u8) Allocator.Error![]u8 {
                return call(gpa, entry, null, input_json);
            }
        }.json;
    }
    @compileError("no query is named " ++ name);
}

pub const JsonCall = fn (Allocator, []const u8) Allocator.Error![]u8;

// By name for `engine/tests/query.zig` and `view_redaction_test.zig`.
pub const checkMoveJson = queryJson("checkMove");
pub const placeFollowersJson = queryJson("placeFollowers");
pub const checkFollowersJson = queryJson("checkFollowers");
pub const moveReachJson = queryJson("moveReach");
pub const visibleModelsJson = queryJson("visibleModels");
pub const measureJson = queryJson("measure");
pub const validTargetsJson = queryJson("validTargets");
pub const unitWeaponsJson = queryJson("unitWeapons");
pub const chargeOptionsJson = queryJson("chargeOptions");
pub const usableAbilitiesJson = queryJson("usableAbilities");
pub const eligibleReactionsJson = queryJson("eligibleReactions");
pub const markerControlJson = queryJson("markerControl");
pub const availableSupplyJson = queryJson("availableSupply");
pub const hashViewJson = queryJson("hashView");

/// Holds the `GameView` JSON in `store`: a result buffer of `WasmResult(Handle)`, which the
/// caller frees with `gpa`.
pub fn setViewJson(gpa: Allocator, store: *ViewStore, input_json: []const u8) Allocator.Error![]u8 {
    const result: WasmResult(ViewStore.Handle) = result: {
        if (input_json.len > input_len_max) break :result .{ .failure = too_large };
        const handle = store.put(gpa, input_json) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnreadableView => break :result .{ .failure = unreadable },
            error.TooManyViews => break :result .{ .failure = "The engine holds too many views." },
        };
        break :result .{ .ok = handle };
    };
    return encode(gpa, result);
}

fn applyEvents(arena: Allocator, input: ApplyInput) RunError!Applied {
    var view = input.view;
    // Bounded by `input_len_max`: each event is a few bytes of JSON at least.
    for (input.events) |event| try game.apply(arena, &view, event);
    return .{ .view = view, .hash = try query.hashView(arena, &view) };
}

fn validateList(arena: Allocator, input: ValidateListInput) game.ApplyError!ListCheck {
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

fn listTotals(arena: Allocator, input: ListTotalsInput) game.ApplyError!lists.Totals {
    return lists.totals(arena, input.rules_version, .{
        .tactical_cards = input.tactical_cards,
        .creep_card = input.creep_card,
        .virus_card = input.virus_card,
        .units = input.units,
    }, input.table_settings);
}

fn legalActions(arena: Allocator, input: LegalActionsInput) RunError![]const ActionKind {
    // `legalActionsOf` expects a view that loads as a board; the one built to check it is kept.
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(&input.view);
    const reader: Reader = .{ .view = &input.view, .scratch = &scratch };
    const actions = query.legalActionsOf(&reader, input.unit);
    try scratch.check();
    return actions;
}

const too_large = "Input is larger than the engine accepts.";
const unreadable = "The engine could not read that input.";

/// A refused call as a result: a full board is told apart from the rest.
fn failed(comptime T: type, err: RunError) WasmResult(T) {
    return switch (err) {
        error.TooManyUnits, error.TooManyModels => .{ .board_full = message(err) },
        else => .{ .failure = message(err) },
    };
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
        error.UnknownView => "The engine does not hold that view.",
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
        error.NoCasualtiesAsked => "No casualties are being picked.",
        error.IllegalPick => "That Model cannot be removed now.",
        error.OutOfMemory => "The engine ran out of memory.",
    };
}

/// One arena per call: parse, run, then encode into a buffer from `gpa`. With a `store`, the
/// input's `view` is a handle into it; without one, the view itself.
fn call(
    gpa: Allocator,
    comptime entry: anytype,
    store: ?*const ViewStore,
    input_json: []const u8,
) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const result: WasmResult(OutputOf(entry.run)) = result: {
        if (input_json.len > input_len_max) break :result .{ .failure = too_large };
        const parsed = inputOf(entry.Input, arena, store, input_json);
        const input = parsed catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnknownView => break :result .{ .failure = message(error.UnknownView) },
            else => break :result .{ .failure = unreadable },
        };
        const output = runWhole(entry.Input, entry.run, arena, input) catch |err| {
            break :result failed(OutputOf(entry.run), err);
        };
        break :result .{ .ok = output };
    };
    return encode(gpa, result);
}

/// Parses `Input`, its `view` looked up in `store` when there is one.
fn inputOf(
    comptime Input: type,
    arena: Allocator,
    store: ?*const ViewStore,
    input_json: []const u8,
) (std.json.ParseError(std.json.Scanner) || error{UnknownView})!Input {
    const held = store orelse return std.json.parseFromSliceLeaky(Input, arena, input_json, .{});
    if (comptime !@hasField(Input, "view")) {
        return std.json.parseFromSliceLeaky(Input, arena, input_json, .{});
    }
    const wire = try std.json.parseFromSliceLeaky(Wire(Input), arena, input_json, .{});
    var input: Input = undefined;
    inline for (@typeInfo(Input).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "view")) continue;
        @field(input, name) = @field(wire, name);
    }
    input.view = (held.get(wire.view) orelse return error.UnknownView).*;
    return input;
}

/// `Input` with a `ViewStore.Handle` for its `view`.
fn Wire(comptime Input: type) type {
    const info = @typeInfo(Input).@"struct";
    var types: [info.field_types.len]type = info.field_types[0..info.field_types.len].*;
    for (info.field_names, &types) |name, *T| {
        if (std.mem.eql(u8, name, "view")) T.* = ViewStore.Handle;
    }
    return @Struct(.auto, null, info.field_names, &types, info.field_attrs);
}

/// What `run` answers with: its result, less any error.
fn OutputOf(comptime run: anytype) type {
    const Return = @typeInfo(@TypeOf(run)).@"fn".return_type.?;
    return switch (@typeInfo(Return)) {
        .error_union => |info| info.payload,
        else => Return,
    };
}

/// Calls `run` with the arena if it takes one, then the whole input or its fields in order.
fn runWhole(
    comptime Input: type,
    comptime run: anytype,
    arena: Allocator,
    input: Input,
) RunError!OutputOf(run) {
    const params = @typeInfo(@TypeOf(run)).@"fn".param_types;
    const takes_arena = params.len > 0 and params[0].? == Allocator;
    const first: usize = if (takes_arena) 1 else 0;
    var args: std.meta.ArgsTuple(@TypeOf(run)) = undefined;
    if (takes_arena) args[0] = arena;
    if (comptime params.len == first + 1 and params[first].? == Input) {
        args[first] = input;
        return @call(.auto, run, args);
    }
    const names = @typeInfo(Input).@"struct".field_names;
    comptime assert(params.len == first + names.len);
    inline for (names, first..) |name, index| {
        const Field = @TypeOf(@field(input, name));
        args[index] = if (comptime params[index].? == *const Field)
            &@field(input, name)
        else
            @field(input, name);
    }
    return @call(.auto, run, args);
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
pub const typescript_exports = typescript_head ++ typescriptQueries() ++ "}\n";

const typescript_head = std.fmt.comptimePrint(
    \\export type WasmResult<T> = {{ ok: T }} | {{ failure: string }} | {{ board_full: string }};
    \\
    \\/**
    \\ * Exports of engine.wasm. Pointers and lengths are byte offsets and counts in `memory`.
    \\ * Every query takes a JSON input written into memory from `alloc` and returns a result
    \\ * buffer: a little-endian u32 length N, then N bytes of JSON `WasmResult`. Free it with
    \\ * `free(ptr, 4 + N)`. They return 0 when out of memory. A query's `view` is a handle from
    \\ * `setView`, not the view.
    \\ *
    \\ * Coordinates and lengths are in 1/100 inch, x right and y down; a Model is named by its
    \\ * index in its Unit's `models`. A refused query is a `failure` with a message to show.
    \\ * The queries see the terrain not in `removed_terrain`, only Units with `deployed` true and
    \\ * `destroyed` false, and BURROWED or SIEGE MODE in a Unit's Size.
    \\ */
    \\export interface EngineExports {{
    \\  memory: WebAssembly.Memory;
    \\  /** Returns 0 when out of memory. */
    \\  alloc(len: number): number;
    \\  free(ptr: number, len: number): void;
    \\  /**
    \\   * Holds a view for the queries: JSON `GameView` in, `WasmResult<number>` out, a handle.
    \\   * At most {d} are held; `dropView` frees one.
    \\   */
    \\  setView(ptr: number, len: number): number;
    \\  dropView(handle: number): void;
    \\
, .{ViewStore.views_max});

fn typescriptQueries() []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        var out: []const u8 = "";
        for (queries) |entry| {
            out = out ++ typescriptDoc(entry.doc) ++
                "  " ++ entry.name ++ "(ptr: number, len: number): number;\n";
        }
        return out;
    }
}

fn typescriptDoc(comptime doc: []const u8) []const u8 {
    comptime {
        if (std.mem.indexOfScalar(u8, doc, '\n') == null) return "  /** " ++ doc ++ " */\n";
        var out: []const u8 = "  /**\n";
        var lines = std.mem.splitScalar(u8, doc, '\n');
        while (lines.next()) |line| out = out ++ "   * " ++ line ++ "\n";
        return out ++ "   */\n";
    }
}

const test_view_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":false,"models":[]}],
    \\"decisions":[]}
;

/// A marine Unit of two and an enemy marine, a wall between the near marine and the enemy.
const board_view_json =
    \\{"rules_version":"v2026_12","round":1,"phase":"movement",
    \\"map":{"width":4400,"height":3000,"terrain":[{"kind":"wall","size":2,"footprint":
    \\[{"x":1000,"y":800},{"x":1100,"y":800},{"x":1100,"y":1200},{"x":1000,"y":1200}]}]},
    \\"units":[{"id":1,"owner":0,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":700,"y":1000},"base":{"circle":{"radius":63}},"damage":0},
    \\{"position":{"x":560,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]},
    \\{"id":2,"owner":1,"profile":"marine","deployed":true,"models":[
    \\{"position":{"x":1500,"y":1000},"base":{"circle":{"radius":63}},"damage":0}]}],
    \\"decisions":[]}
;

const unreadable_result = "{\"failure\":\"" ++ unreadable ++ "\"}";

fn expectResult(expected_json: []const u8, buffer: []const u8) !void {
    const json_len = std.mem.readInt(u32, buffer[0..result_header_len], .little);
    try std.testing.expectEqual(buffer.len - result_header_len, json_len);
    try std.testing.expectEqualStrings(expected_json, buffer[result_header_len..]);
}

/// The JSON of `call(input)`'s result; the caller frees it.
fn resultOf(call_json: JsonCall, input: []const u8) ![]u8 {
    const gpa = std.testing.allocator;
    const buffer = try call_json(gpa, input);
    defer gpa.free(buffer);
    return gpa.dupe(u8, buffer[result_header_len..]);
}

test {
    _ = ViewStore;
    _ = preview;
}

test "applyEvents returns the applied view and its hash" {
    const gpa = std.testing.allocator;
    const input = "{\"view\":" ++ test_view_json ++
        ",\"events\":[{\"decision_pushed\":{\"activation\":{\"player\":1}}}]}";
    const buffer = try queryJson("applyEvents")(gpa, input);
    defer gpa.free(buffer);
    try std.testing.expect(std.mem.indexOf(u8, buffer, "\"decisions\":[{\"activation\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, buffer, "\"hash\":\"") != null);
}

test "applyEvents turns refused events and bad JSON into failures" {
    const gpa = std.testing.allocator;
    const resolve = "{\"view\":" ++ test_view_json ++
        ",\"events\":[{\"decision_pushed\":{\"activation\":{\"player\":1}}}," ++
        "{\"decision_resolved\":{}},{\"decision_resolved\":{}}]}";
    const refused = try queryJson("applyEvents")(gpa, resolve);
    defer gpa.free(refused);
    try expectResult("{\"failure\":\"No decision is pending.\"}", refused);
    const malformed = try queryJson("applyEvents")(gpa, "{\"view\":3}");
    defer gpa.free(malformed);
    try expectResult(unreadable_result, malformed);
}

test "a full board is a board_full result, any other refusal a failure" {
    const gpa = std.testing.allocator;
    const full = try encode(gpa, failed(u8, error.TooManyModels));
    defer gpa.free(full);
    try expectResult("{\"board_full\":\"There are too many Models.\"}", full);
    const other = try encode(gpa, failed(u8, error.UnknownUnit));
    defer gpa.free(other);
    try expectResult("{\"failure\":\"There is no such Unit.\"}", other);
}

test "legalActions accepts input up to input_len_max bytes" {
    const gpa = std.testing.allocator;
    const input = try gpa.alloc(u8, input_len_max + 1);
    defer gpa.free(input);
    const json = "{\"view\":" ++ test_view_json ++ ",\"unit\":1}";
    @memset(input, ' ');
    @memcpy(input[0..json.len], json);

    const at_limit = try queryJson("legalActions")(gpa, input[0..input_len_max]);
    defer gpa.free(at_limit);
    try expectResult("{\"ok\":[]}", at_limit);
    const over_limit = try queryJson("legalActions")(gpa, input);
    defer gpa.free(over_limit);
    try expectResult("{\"failure\":\"" ++ too_large ++ "\"}", over_limit);
}

test "an export reads its view from the store, and an unknown handle is a failure" {
    const gpa = std.testing.allocator;
    var store: ViewStore = .{};
    const set = try setViewJson(gpa, &store, board_view_json);
    defer gpa.free(set);
    try expectResult("{\"ok\":1}", set);
    defer store.drop(1);

    const legal = comptime queries[1];
    comptime assert(std.mem.eql(u8, legal.name, "legalActions"));
    const by_handle = try exportJson(legal, gpa, &store, "{\"view\":1,\"unit\":1}");
    defer gpa.free(by_handle);
    const by_value = try queryJson("legalActions")(gpa, "{\"view\":" ++ board_view_json ++
        ",\"unit\":1}");
    defer gpa.free(by_value);
    try std.testing.expectEqualStrings(by_value, by_handle);

    const unknown = try exportJson(legal, gpa, &store, "{\"view\":2,\"unit\":1}");
    defer gpa.free(unknown);
    try expectResult("{\"failure\":\"The engine does not hold that view.\"}", unknown);
    const unread = try setViewJson(gpa, &store, "{\"round\":");
    defer gpa.free(unread);
    try expectResult(unreadable_result, unread);
}

test "previewMove answers as checkMove, placeFollowers and checkFollowers do" {
    const gpa = std.testing.allocator;
    const view = "{\"view\":" ++ board_view_json;
    const move = ",\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":1400}}";
    const check = try resultOf(checkMoveJson, view ++ move ++ "}");
    defer gpa.free(check);
    const spots = try resultOf(placeFollowersJson, view ++ move ++ "}");
    defer gpa.free(spots);
    const previewed = try resultOf(queryJson("previewMove"), view ++ move ++ ",\"placed\":[]}");
    defer gpa.free(previewed);
    // `{"ok":X}` of each, unwrapped.
    const expected = try std.fmt.allocPrint(
        gpa,
        "{{\"ok\":{{\"check\":{s},\"spots\":{s},\"followers_check\":null,\"reach\":",
        .{ check[6 .. check.len - 1], spots[6 .. spots.len - 1] },
    );
    defer gpa.free(expected);
    try std.testing.expect(std.mem.startsWith(u8, previewed, expected));
    try std.testing.expect(!std.mem.endsWith(u8, previewed, "\"reach\":null}}"));

    // A drawn way is not snapped.
    const illegal = ",\"move\":{\"unit\":1,\"leader\":0,\"to\":{\"x\":700,\"y\":2000}," ++
        "\"waypoints\":[]}";
    const refused = try resultOf(queryJson("previewMove"), view ++ illegal ++ ",\"placed\":[]}");
    defer gpa.free(refused);
    const no_spots = "\"spots\":[],\"followers_check\":null";
    try std.testing.expect(std.mem.indexOf(u8, refused, no_spots) != null);
}

test "visibleModelsAll answers as visibleModels does, for every other Unit" {
    const gpa = std.testing.allocator;
    const view = "{\"view\":" ++ board_view_json;
    const seen = try resultOf(visibleModelsJson, view ++ ",\"a\":1,\"b\":2}");
    defer gpa.free(seen);
    const all = try resultOf(queryJson("visibleModelsAll"), view ++ ",\"unit\":1}");
    defer gpa.free(all);
    const expected = try std.fmt.allocPrint(
        gpa,
        "{{\"ok\":[{{\"unit\":2,\"seen\":{s}}}]}}",
        .{seen[6 .. seen.len - 1]},
    );
    defer gpa.free(expected);
    try std.testing.expectEqualStrings(expected, all);
    // No other Unit on the battlefield: nothing is asked, not even whether the observer is there.
    const alone = try resultOf(queryJson("visibleModelsAll"), "{\"view\":" ++ test_view_json ++
        ",\"unit\":7}");
    defer gpa.free(alone);
    try std.testing.expectEqualStrings("{\"ok\":[]}", alone);
}

test "triggerNamed gives each Unit a Trigger names once" {
    const gpa = std.testing.allocator;
    const charge = "{\"charge_declared\":{\"unit\":3,\"targets\":[5,3,7]}}";
    const named = try queryJson("triggerNamed")(gpa, charge);
    defer gpa.free(named);
    try expectResult("{\"ok\":[3,5,7]}", named);
}

test "validateList reports on a list, and fails on an unknown card" {
    const gpa = std.testing.allocator;
    const input =
        \\{"list":{"faction_card":"terran_armed_forces",
        \\"units":[{"profile":"marine","models":6}],
        \\"mission_cards":["supply_drop","frontlines"],
        \\"deployment_cards":["typhoon","gauntlet"]},
        \\"rules_version":"v2026_12","table_settings":{"scale":"standard"}}
    ;
    const legal = try queryJson("validateList")(gpa, input);
    defer gpa.free(legal);
    const prefix = "{\"ok\":{\"report\":{\"violations\":[],\"slots_used\":";
    try std.testing.expect(std.mem.startsWith(u8, legal[result_header_len..], prefix));
    const xel_naga = "{\"list\":{\"faction_card\":\"xel_naga\"}}";
    const unknown = try queryJson("validateList")(gpa, xel_naga);
    defer gpa.free(unknown);
    try expectResult(unreadable_result, unknown);
}

test "validateList gives each violation its message, in order, with no Faction Card too" {
    const gpa = std.testing.allocator;
    const input =
        \\{"list":{"faction_card":null,"tactical_cards":[],"creep_card":null,"virus_card":null,
        \\"units":[],"mission_cards":[],"deployment_cards":[]},
        \\"rules_version":"v2026_12","table_settings":{"scale":"standard"}}
    ;
    const buffer = try queryJson("validateList")(gpa, input);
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
    try std.testing.expectEqual(.faction_card_missing, check.report.violations[0].rule);
    try std.testing.expectEqual(check.report.violations.len, check.messages.len);
    for (check.report.violations, check.messages) |violation, text| {
        try std.testing.expectEqualStrings(violation.rule.message(), text);
    }
}

test "listTotals prices the rulebook example with no Faction Card" {
    const gpa = std.testing.allocator;
    const input =
        \\{"rules_version":"v2026_12","table_settings":{"scale":"standard"},
        \\"tactical_cards":["barracks","barracks_proxy","factory","orbital_command","academy",
        \\"engineering_bay"],"creep_card":null,"virus_card":null,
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
    const buffer = try queryJson("listTotals")(gpa, input);
    defer gpa.free(buffer);
    const prefix = "{\"ok\":{\"minerals_spent\":1760,\"minerals_max\":2000,\"gas_spent\":195," ++
        "\"gas_max\":200,\"supply\":13,\"units\":[";
    try std.testing.expect(std.mem.startsWith(u8, buffer[result_header_len..], prefix));
    const unknown = try queryJson("listTotals")(gpa, "{\"rules_version\":\"v2026_12\"}");
    defer gpa.free(unknown);
    try expectResult(unreadable_result, unknown);
}

test "tableLimits: a scale and Custom" {
    const gpa = std.testing.allocator;
    const scale = try queryJson("tableLimits")(gpa, "{\"scale\":\"skirmish\"}");
    defer gpa.free(scale);
    try expectResult("{\"ok\":{\"minerals_max\":1000,\"gas_max\":100}}", scale);
    const custom_json = "{\"custom\":{\"minerals_max\":3000,\"gas_max\":40}}";
    const custom = try queryJson("tableLimits")(gpa, custom_json);
    defer gpa.free(custom);
    try expectResult("{\"ok\":{\"minerals_max\":3000,\"gas_max\":40}}", custom);
}

test "tokenBase: a Force Wall is the 100 x 40 mm oval" {
    const gpa = std.testing.allocator;
    const wall = try queryJson("tokenBase")(gpa, "{\"kind\":\"force_wall\"}");
    defer gpa.free(wall);
    try expectResult("{\"ok\":{\"oval\":{\"radius\":79,\"half_spine\":118}}}", wall);
    const field = try queryJson("tokenBase")(gpa, "{\"kind\":\"force_field\"}");
    defer gpa.free(field);
    try expectResult("{\"ok\":{\"circle\":{\"radius\":157}}}", field);
}

test "supply: R-086 and Units in Reserves" {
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
    const buffer = try queryJson("supply")(gpa, input);
    defer gpa.free(buffer);
    try expectResult(
        "{\"ok\":{\"pool\":6,\"players\":[{\"fielded\":0,\"available\":6}," ++
            "{\"fielded\":1,\"available\":5}]," ++
            "\"units\":[{\"unit\":1,\"current\":1},{\"unit\":2,\"current\":1}," ++
            "{\"unit\":3,\"current\":1}]}}",
        buffer,
    );
}

test "checkBattlefield passes an empty battlefield and refuses unknown fields" {
    const gpa = std.testing.allocator;
    const map = "{\"width\":5400,\"height\":3600,\"terrain\":[]";
    const passed = try queryJson("checkBattlefield")(gpa, "{\"map\":" ++ map ++ "}}");
    defer gpa.free(passed);
    try expectResult("{\"ok\":{\"problems\":[]}}", passed);
    const with_art = try queryJson("checkBattlefield")(gpa, "{\"map\":" ++ map ++ ",\"art\":1}}");
    defer gpa.free(with_art);
    try expectResult(unreadable_result, with_art);
}

test "lineOfSight and clearanceObstacles answer on an empty battlefield" {
    const gpa = std.testing.allocator;
    const map = "{\"width\":5400,\"height\":3600,\"terrain\":[]}";
    const base = "{\"circle\":{\"centre\":{\"x\":500,\"y\":500},\"radius\":63}," ++
        "\"size\":1,\"flying\":false,\"footing\":null}";
    const input = "{\"map\":" ++ map ++ ",\"a\":" ++ base ++ ",\"b\":" ++ base ++ "}";
    const seen = try queryJson("lineOfSight")(gpa, input);
    defer gpa.free(seen);
    const visible = "{\"ok\":{\"visible\":true";
    try std.testing.expect(std.mem.startsWith(u8, seen[result_header_len..], visible));
    const clearance = try queryJson("clearanceObstacles")(gpa, "{\"map\":" ++ map ++ "}");
    defer gpa.free(clearance);
    const prefix = "{\"ok\":{\"walls\":[],\"small\":{\"gap_width\":100";
    try std.testing.expect(std.mem.startsWith(u8, clearance[result_header_len..], prefix));
}

test "EngineExports lists exactly the exports of wasm.zig and every query" {
    const wasm_source = @embedFile("wasm.zig");
    const marker = "interface EngineExports";
    const interface_start = std.mem.indexOf(u8, typescript_exports, marker) orelse
        return error.InterfaceMissing;
    const interface = typescript_exports[interface_start..];

    var exported: u32 = queries.len;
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
