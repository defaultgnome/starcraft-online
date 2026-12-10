//! Work waiting on a decision (server only: not in `GameView`, not hashed). Each payload is
//! declared by the file that resumes it.

const std = @import("std");
const activation_resolution = @import("flow/activation_resolution.zig");
const charge = @import("actions/charge.zig");
const sequence = @import("attack/sequence.zig");
const casualties = @import("attack/casualties.zig");
const reactions = @import("reactions.zig");
const ctx = @import("abilities/ctx.zig");
const scoring = @import("flow/scoring.zig");
const draft = @import("flow/draft.zig");
const close_combat = @import("actions/close_combat.zig");
const ranged_attack = @import("actions/ranged_attack.zig");
const phases = @import("flow/phases.zig");
const hits = @import("abilities/hits.zig");
const displacement = @import("actions/displacement.zig");

pub const Resolution = struct {
    /// The decision stack length at which it waits; below that, it resumes.
    waits_on_depth: u8,
    kind: Kind,
    /// Set by `decision_stack.zig`. Not hashed, not in an event.
    resumes: Resumes = .when_gone,

    /// `when_gone`: `step` resumes it once no Decision is left above it. `with_answer`: the
    /// handler of the Decision it waits on takes it back with the answer, so `step` never does.
    pub const Resumes = enum { when_gone, with_answer };
    pub const Tag = std.meta.Tag(Kind);

    pub const Kind = union(enum) {
        activation: activation_resolution.ActivationResolution,
        charge: charge.ChargeResolution,
        attack: sequence.AttackResolution,
        casualties: casualties.CasualtyResolution,
        reaction_offer: reactions.OfferResolution,
        ability: ctx.AbilityResolution,
        scoring: scoring.ScoringResolution,
        draft: draft.DraftResolution,
        close_combat: close_combat.CloseCombatResolution,
        ranged_attack: ranged_attack.RangedAttackResolution,
        round_start: phases.RoundStartResolution,
        hits: hits.HitsResolution,
        displacement: displacement.DisplacementResolution,
    };
};
