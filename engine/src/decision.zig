//! A pending decision. Game flow is a stack of them (ADR-0005): the top names the player who
//! acts next, and only that player's commands are legal.

const std = @import("std");
const data = @import("data");
const ids = @import("ids.zig");
const AbilityOwner = @import("command.zig").AbilityOwner;
const Trigger = @import("trigger.zig").Trigger;

pub const ChoiceKind = enum {
    generic,
    first_activation,
    first_player_marker,
    effect_order,
    colour,
    draft_control,
    claim_marker,
};

pub const DraftKind = enum {
    generic,
    remove_mission,
    pick_mission,
    remove_deployment,
    pick_deployment,
};

pub const Decision = union(enum) {
    activation: Activation,
    /// Pushed only when some reaction is eligible and affordable.
    reaction_window: ReactionWindow,
    choice: Choice,
    draft_pick: DraftPick,
    unit_turn: UnitTurn,
    charge_move: ChargeMove,
    casualties: Casualties,
    /// An ability waits for targets or a position.
    ability_input: AbilityInput,
    /// A token or Unit with DISPLACEMENT is set beside the Leading Model: the player names where.
    displacement: Displacement,

    pub const Displacement = struct {
        /// The Leading Model's player.
        player: ids.PlayerId,
        /// The Unit whose Leading Model `leader` the thing is set beside.
        unit: ids.UnitId,
        leader: ids.ModelIndex,
        thing: Thing,

        pub const Thing = union(enum) {
            token: u16,
            unit: ids.UnitId,
        };
    };

    pub const AbilityInput = struct {
        player: ids.PlayerId,
        owner: AbilityOwner,
        ability: data.AbilityId,
        kind: InputKind,
        /// Set: the answer Deploys a Unit from Reserves at this Faction Indicator, naming the
        /// Unit and the Leading Model's spot.
        indicator: ?u16 = null,
    };

    pub const InputKind = enum {
        generic,
        targets,
        /// Where Models are set: the command's `path`.
        path,
    };

    pub const Activation = struct {
        player: ids.PlayerId,
    };

    pub const ReactionWindow = struct {
        player: ids.PlayerId,
        /// What opened the window: what `eligibleReactions` is asked with.
        trigger: Trigger = .unspecified,
    };

    pub const Choice = struct {
        player: ids.PlayerId,
        option_count: u8,
        /// Pre-selected in the UI; a timeout resolves to it.
        option_default: u8,
        kind: ChoiceKind = .generic,
        /// For `claim_marker`: who claims what. Option 0 claims, option 1 does not.
        unit: ?ids.UnitId = null,
        marker: ?u8 = null,
    };

    pub const DraftPick = struct {
        player: ids.PlayerId,
        option_count: u8,
        kind: DraftKind = .generic,
        /// Card ids of `kind`, as integers. Not `u8`: std.json writes a `[]const u8` as a string.
        options: []const u16 = &.{},
        /// The seat that brought each option, parallel to `options`.
        owners: []const u16 = &.{},
    };

    pub const UnitTurn = struct {
        player: ids.PlayerId,
        unit: ids.UnitId,
        stage: Stage,

        pub const Stage = enum { before_action, in_action, after_action };
    };

    pub const ChargeMove = struct {
        player: ids.PlayerId,
        unit: ids.UnitId,
        /// Charge Roll Distance, 1/100 inch.
        distance: u32,
    };

    pub const Casualties = struct {
        player: ids.PlayerId,
        unit: ids.UnitId,
        removable_max: u8,
        default: []const ids.ModelIndex,
        /// Bit i: Model i may die, by the attacker's Line of Sight (every Model, when
        /// Engaged or without that rule).
        eligible: u32,
    };

    pub fn player(decision: Decision) ids.PlayerId {
        return switch (decision) {
            inline else => |payload| payload.player,
        };
    }
};

test "player names who acts" {
    const choice: Decision.Choice = .{ .player = 1, .option_count = 3, .option_default = 0 };
    const decision: Decision = .{ .choice = choice };
    try std.testing.expectEqual(@as(ids.PlayerId, 1), decision.player());
}
