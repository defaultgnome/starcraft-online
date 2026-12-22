//! Why the engine refused a command. Each has one human message for the player.

const std = @import("std");

pub const Rejection = enum {
    no_decision_pending,
    not_your_decision,
    command_retired,
    wrong_decision,
    unit_not_found,
    unit_not_yours,
    already_activated,
    not_eligible_now,
    unit_in_reserves,
    unit_engaged,
    unit_not_engaged,
    not_enough_supply,
    path_blocked,
    path_too_long,
    end_illegal,
    not_in_coherency,
    charge_priority,
    deploy_refused,
    in_zone_of_influence,
    target_illegal,
    target_out_of_range,
    target_not_visible,
    weapon_wrong_phase,
    weapon_already_fired,
    weapon_needs_siege_mode,
    template_not_supported,
    template_misplaced,
    charge_targets_illegal,
    ability_wrong_phase,
    ability_used_up,
    ability_not_implemented,
    cost_unpaid,
    payment_illegal,
    reaction_used,
    casualty_illegal,
    waypoints_too_many,
    pass_not_allowed,
    game_over,
    too_many_tokens,
    board_full,

    pub fn message(rejection: Rejection) []const u8 {
        return messages.get(rejection);
    }
};

const messages: std.enums.EnumArray(Rejection, []const u8) = .init(.{
    .no_decision_pending = "Nothing is waiting for a decision right now.",
    .not_your_decision = "It is the other player's turn to decide.",
    .command_retired = "That command is no longer used.",
    .wrong_decision = "That is not what the game is asking for right now.",
    .unit_not_found = "There is no such Unit.",
    .unit_not_yours = "That Unit is not yours.",
    .already_activated = "That Unit has already activated this Phase.",
    .not_eligible_now = "That Unit cannot do that now.",
    .unit_in_reserves = "That Unit is in Reserves.",
    .unit_engaged = "That Unit is Engaged.",
    .unit_not_engaged = "That Unit is not Engaged.",
    .not_enough_supply = "You do not have enough Supply.",
    .path_blocked = "Something blocks that path.",
    .path_too_long = "That path is longer than the Unit can move.",
    .end_illegal = "The move cannot end there.",
    .not_in_coherency = "The Unit would not be in Coherency.",
    .charge_priority = "A Charge sets Models in Base-to-Base contact first, then within " ++
        "Engagement Range: a Model could be closer.",
    .deploy_refused = "The Unit cannot Deploy there.",
    .in_zone_of_influence = "That is inside the enemy's Zone of Influence.",
    .target_illegal = "That cannot be targeted.",
    .target_out_of_range = "The target is out of range.",
    .target_not_visible = "The target is not visible.",
    .weapon_wrong_phase = "That weapon cannot be used in this Phase.",
    .weapon_already_fired = "That weapon has already been used.",
    .weapon_needs_siege_mode = "That weapon needs Siege Mode.",
    .template_misplaced = "The template must cover as much of the target's base as it can.",
    .template_not_supported = "Flamer Template weapons are not supported yet.",
    .charge_targets_illegal = "Those Units cannot be charged.",
    .ability_wrong_phase = "That ability cannot be used in this Phase.",
    .ability_used_up = "That ability has been used up.",
    .ability_not_implemented = "That ability is not supported yet.",
    .cost_unpaid = "The cost has not been paid.",
    .payment_illegal = "Those cards cannot pay that cost.",
    .reaction_used = "You have already used a Reaction.",
    .casualty_illegal = "Those Models cannot be removed in that order.",
    .waypoints_too_many = "That path has too many waypoints.",
    .pass_not_allowed = "You cannot Pass now.",
    .game_over = "The game is over.",
    .too_many_tokens = "There is no room for another token.",
    .board_full = "There is no room for more Models.",
});

test "every rejection has a message" {
    inline for (@typeInfo(Rejection).@"enum".field_names) |name| {
        try std.testing.expect(@field(Rejection, name).message().len > 0);
    }
}
