//! What happened, small and concrete (ADR-0006). Append-only: add kinds or fields with
//! defaults; never rename, remove or change the meaning of one (`wound_applied_v2` instead).
//! `apply.zig` says what each does to a view.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const command = @import("command.zig");
const decision = @import("decision.zig");
const effect = @import("effect.zig");
const game_view = @import("game_view.zig");
const MissionMarker = @import("marker.zig").MissionMarker;
const Phase = @import("phase.zig").Phase;
const CardIndex = @import("player.zig").CardIndex;
const PlayerColour = @import("player.zig").PlayerColour;
const Token = @import("token.zig").Token;
const Unit = @import("unit.zig").Unit;
const Model = @import("unit.zig").Model;
const Side = data.DeploymentCard.Side;

pub const DicePurpose = enum {
    unspecified,
    roll_off,
    charge,
    hit,
    surge,
    armour,
    evade,
    impact,
    long_range_hit,
    marker,
    ability,
};

pub const AttackStage = enum { hit, surge, armour, evade, damage };

pub const Event = union(enum) {
    phase_started: PhaseStarted,
    decision_pushed: decision.Decision,
    /// Pops the top decision.
    decision_resolved,
    /// Carries the full unit: under Closed Lists this is when the opponent first sees it.
    unit_deployed: Unit,
    model_moved: ModelMoved,
    dice_rolled: DiceRolled,
    /// Never emitted: Damage is a Unit pool (`damage_added`).
    wound_applied: WoundApplied,
    model_removed: ModelRef,
    stage_changed: game_view.GameView.Stage,
    colour_set: ColourSet,
    card_drafted: CardDrafted,
    mission_set: data.MissionCardId,
    deployment_set: data.DeploymentCardId,
    first_player_set: FirstPlayerSet,
    round_started: RoundStarted,
    unit_activated: UnitRef,
    activation_marked: ActivationMarked,
    activation_cleared: UnitRef,
    player_passed: PlayerRef,
    leading_model_moved: LeadingModelMoved,
    terrain_removed: TerrainRemoved,
    coherency_set: CoherencySet,
    disengaged: Disengaged,
    charge_declared: ChargeDeclared,
    charge_failed: UnitRef,
    attack_declared: AttackDeclared,
    attack_pools: AttackPools,
    damage_added: DamageAdded,
    damage_removed: DamageRemoved,
    supply_reduced: SupplyReduced,
    unit_returned_to_reserves: UnitRef,
    status_changed: StatusChanged,
    effect_added: EffectAdded,
    effect_removed: EffectRemoved,
    ability_used: AbilityUsed,
    card_exhausted: CardExhausted,
    token_added: Token,
    token_removed: TokenRef,
    marker_changed: MarkerChanged,
    /// A Unit takes a Mission Marker with it, or with null no longer does.
    marker_carried: MarkerCarried,
    victory_points_scored: VictoryPointsScored,
    round_cleaned_up,
    phase_cleaned_up,
    game_ended: game_view.GameResult,
    /// A Closed Lists Unit shown without being deployed, as the game ends.
    unit_revealed: Unit,
    /// An Activation of a Unit that cannot be named yet (Closed Lists): what `unit_activated`
    /// does, without the Unit.
    activation_started: PlayerRef,
    card_readied: CardReadied,
    token_moved: TokenMoved,
    /// A Model comes back to its Unit (RESPAWN).
    model_returned: ModelReturned,
    /// The Unit leaves play without being Destroyed: no one scores it.
    unit_removed: UnitRef,
    /// A stretch of table edge `player` may not deploy from until the End of the Round.
    edge_denied: EdgeDenied,
    /// The Unit that must activate next, or null for no such Unit.
    next_activation_set: NextActivation,
    /// The player's next `count` Activations follow one another (Executor's Will).
    activations_owed_set: ActivationsOwed,
    /// The Unit's fired weapons go back to the first `count`: what a Borrowed Action fired is
    /// forgotten once it is over (R-116).
    weapons_fired_cut: WeaponsFiredCut,
    /// The Damage a Unit just received, after every modifier: for the log and the screen only.
    /// `damage_added` cannot say it, as the Damage of removed Models never stays on the Unit.
    damage_dealt: DamageDealt,

    pub const DamageDealt = struct {
        unit: ids.UnitId,
        amount: u16,
    };

    pub const ActivationsOwed = struct {
        player: ids.PlayerId,
        count: u16,
    };

    pub const WeaponsFiredCut = struct {
        unit: ids.UnitId,
        count: u8,
    };

    pub const CardReadied = struct {
        player: ids.PlayerId,
        card: CardIndex,
    };

    pub const TokenMoved = struct {
        id: u16,
        circle: geometry.Circle,
    };

    pub const ModelReturned = struct {
        unit: ids.UnitId,
        model: Model,
    };

    pub const EdgeDenied = struct {
        player: ids.PlayerId,
        side: Side,
        /// Along the edge, in 1/100 inch: x for top and bottom, y for left and right.
        from: i32,
        to: i32,
    };

    pub const NextActivation = struct {
        unit: ?ids.UnitId,
    };

    pub const PhaseStarted = struct {
        round: u8,
        phase: Phase,
    };

    pub const ModelRef = struct {
        unit: ids.UnitId,
        model: ids.ModelIndex,
    };

    pub const ModelMoved = struct {
        unit: ids.UnitId,
        model: ids.ModelIndex,
        to: geometry.Point,
        /// Which way the Model ends facing.
        facing: geometry.Facing = 0,
    };

    pub const DiceRolled = struct {
        results: []const DieFace,
        player: ?ids.PlayerId = null,
        purpose: DicePurpose = .unspecified,
        target_number: ?u4 = null,
    };

    /// 1 to 6. Not `u8`: std.json writes a `[]const u8` as a string.
    pub const DieFace = u4;

    pub const WoundApplied = struct {
        unit: ids.UnitId,
        model: ids.ModelIndex,
        damage: u8,
    };

    pub const UnitRef = struct {
        unit: ids.UnitId,
    };

    pub const PlayerRef = struct {
        player: ids.PlayerId,
    };

    pub const ColourSet = struct {
        player: ids.PlayerId,
        colour: PlayerColour,
    };

    pub const CardDrafted = struct {
        kind: decision.DraftKind,
        index: u8,
    };

    pub const FirstPlayerSet = struct {
        player: ids.PlayerId,
        /// No one else claims the marker this Phase.
        locked: bool = false,
    };

    pub const RoundStarted = struct {
        round: u8,
    };

    pub const ActivationMarked = struct {
        unit: ids.UnitId,
        phase: Phase,
    };

    pub const LeadingModelMoved = struct {
        unit: ids.UnitId,
        model: ids.ModelIndex,
        /// Where it went through; the last point is where it ends.
        path: []const geometry.Point,
        /// Which way the Leading Model ends facing.
        facing: geometry.Facing = 0,
    };

    pub const TerrainRemoved = struct {
        terrain: ids.TerrainId,
    };

    pub const CoherencySet = struct {
        unit: ids.UnitId,
        in_coherency: bool,
    };

    pub const Disengaged = struct {
        unit: ids.UnitId,
        penalty: bool,
    };

    pub const ChargeDeclared = struct {
        unit: ids.UnitId,
        targets: []const ids.UnitId,
    };

    pub const AttackDeclared = struct {
        unit: ids.UnitId,
        weapon: u8,
        target: ids.UnitId,
        spotter: ?ModelRef,
    };

    /// The dice in each pool after a stage.
    pub const AttackPools = struct {
        stage: AttackStage,
        attack: u8,
        armour: u8,
        damage: u8,
    };

    pub const DamageAdded = struct {
        unit: ids.UnitId,
        amount: u16,
        non_lethal: bool,
    };

    pub const DamageRemoved = struct {
        unit: ids.UnitId,
        amount: u16,
    };

    pub const SupplyReduced = struct {
        unit: ids.UnitId,
        owner: ids.PlayerId,
        amount: u8,
    };

    pub const StatusChanged = struct {
        unit: ids.UnitId,
        status: effect.StatusKind,
        on: bool,
    };

    pub const EffectAdded = struct {
        unit: ids.UnitId,
        effect: effect.Effect,
    };

    pub const EffectRemoved = struct {
        unit: ids.UnitId,
        source: data.AbilityId,
    };

    pub const AbilityUsed = struct {
        owner: command.AbilityOwner,
        player: ids.PlayerId,
        ability: data.AbilityId,
        /// The acting Unit.
        unit: ?ids.UnitId,
        targets: []const command.Target,
    };

    pub const CardExhausted = struct {
        player: ids.PlayerId,
        card: CardIndex,
    };

    pub const TokenRef = struct {
        id: u16,
    };

    pub const MarkerChanged = struct {
        marker: u8,
        value: MissionMarker,
    };

    pub const MarkerCarried = struct {
        unit: ids.UnitId,
        marker: ?u8,
    };

    pub const VictoryPointsScored = struct {
        player: ids.PlayerId,
        amount: u16,
        /// Scored for destroyed Supply rather than the Mission.
        supply: bool,
        /// The Mission Marker that scored it alone (Gather), if any.
        marker: ?u8 = null,
    };
};
