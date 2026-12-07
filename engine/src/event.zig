//! What happened, small and concrete (ADR-0006). Append-only: add kinds or fields with
//! defaults; never rename, remove or change the meaning of one (`wound_applied_v2` instead).

const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const Decision = @import("decision.zig").Decision;
const Phase = @import("phase.zig").Phase;
const Unit = @import("unit.zig").Unit;

pub const Event = union(enum) {
    phase_started: PhaseStarted,
    decision_pushed: Decision,
    /// Pops the top decision.
    decision_resolved,
    /// Carries the full unit: under Closed Lists this is when the opponent first sees it.
    unit_deployed: Unit,
    model_moved: ModelMoved,
    dice_rolled: DiceRolled,
    wound_applied: WoundApplied,
    model_removed: ModelRef,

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
    };

    pub const DiceRolled = struct {
        results: []const DieFace,
    };

    /// 1 to 6. Not `u8`: std.json writes a `[]const u8` as a string.
    pub const DieFace = u4;

    pub const WoundApplied = struct {
        unit: ids.UnitId,
        model: ids.ModelIndex,
        damage: u8,
    };
};
