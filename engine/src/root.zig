//! The rules engine: pure Zig, no I/O, caller-provided allocator (ARCHITECTURE §6).

const game = @import("game.zig");
const ids = @import("ids.zig");

pub const query = @import("query.zig");
pub const geometry = @import("geometry.zig");
pub const lists = @import("lists.zig");
pub const wasm_abi = @import("wasm_abi.zig");
pub const abilities = @import("abilities.zig");

pub const PlayerId = ids.PlayerId;
pub const UnitId = ids.UnitId;
pub const ModelIndex = ids.ModelIndex;
pub const TerrainId = ids.TerrainId;
pub const player_count = ids.player_count;

pub const ActionKind = @import("action.zig").ActionKind;
pub const Command = @import("command.zig").Command;
pub const Decision = @import("decision.zig").Decision;
pub const Event = @import("event.zig").Event;
pub const GameView = @import("game_view.zig").GameView;
pub const GameResult = @import("game_view.zig").GameResult;
pub const Player = @import("player.zig").Player;
pub const CardState = @import("player.zig").CardState;
pub const CardRef = @import("player.zig").CardRef;
pub const CardIndex = @import("player.zig").CardIndex;
pub const Effect = @import("effect.zig").Effect;
pub const Statuses = @import("effect.zig").Statuses;
pub const StatusKind = @import("effect.zig").StatusKind;
pub const MissionMarker = @import("marker.zig").MissionMarker;
pub const Token = @import("token.zig").Token;
pub const Trigger = @import("trigger.zig").Trigger;
pub const TriggerKind = @import("trigger.zig").TriggerKind;
pub const Target = @import("command.zig").Target;
pub const AbilityOwner = @import("command.zig").AbilityOwner;
pub const LeaderPath = @import("command.zig").LeaderPath;
pub const ChoiceKind = @import("decision.zig").ChoiceKind;
pub const DraftKind = @import("decision.zig").DraftKind;
pub const DicePurpose = @import("event.zig").DicePurpose;
pub const AttackStage = @import("event.zig").AttackStage;
pub const Battlefield = @import("battlefield.zig").Battlefield;
pub const Phase = @import("phase.zig").Phase;
pub const Rejection = @import("rejection.zig").Rejection;
pub const RulesVersion = @import("rules_version.zig").RulesVersion;
pub const Setup = @import("setup.zig").Setup;
pub const State = @import("state.zig").State;
pub const Model = @import("unit.zig").Model;
pub const Unit = @import("unit.zig").Unit;

pub const StepResult = game.StepResult;
pub const decision_stack_depth_max = game.decision_stack_depth_max;
pub const ApplyError = game.ApplyError;
pub const newGame = game.newGame;
pub const step = game.step;
pub const apply = game.apply;
pub const view = game.view;
pub const legalActions = query.legalActions;

test {
    _ = @import("abilities.zig");
    _ = @import("ability_limits.zig");
    _ = @import("action.zig");
    _ = @import("apply.zig");
    _ = @import("content.zig");
    _ = @import("decision.zig");
    _ = @import("game.zig");
    _ = @import("game_view.zig");
    _ = @import("geometry.zig");
    _ = @import("lists.zig");
    _ = @import("query.zig");
    _ = @import("rejection.zig");
    _ = @import("rules_version.zig");
    _ = @import("wasm_abi.zig");
    _ = @import("wire_test.zig");
}
