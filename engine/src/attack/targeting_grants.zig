//! Reactions to `attack_declared` that change what a Ranged Attack may be aimed at (Smart
//! Shells, Shaped Blast). Targeting runs before any window opens, so it asks them here, and a
//! Batch whose command names one uses it as it is declared.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const ask = @import("../rules/ask.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const effect = @import("../effect.zig");
const weapon_keywords = @import("keywords.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const listing = @import("../query/abilities.zig");
const owners = @import("../abilities/owner.zig");
const use_file = @import("../abilities/use.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Trigger = @import("../trigger.zig").Trigger;

pub const Grant = struct {
    ability: data.AbilityId,
    keywords: []const effect.WeaponKeyword,
};

/// The attacker's own free Reactions it could use on this Batch that would give its weapon
/// something. An INSTANT weapon takes none.
pub fn available(
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error![]const Grant {
    const unit = reader.unit(attacker);
    const carried = reader.loadout(attacker);
    if (weapon >= carried.count or reader.view.findUnit(target) == null) return &.{};
    const slot = &carried.weapons[weapon];
    const id = slot.weapon.id;
    const trigger = triggerOf(attacker, id, target);
    const player = unit.owner;
    const view = reader.view;
    const options = try listing.reactionsOf(reader, player, trigger);
    var found: std.ArrayList(Grant) = .empty;
    for (options) |option| {
        if (option.owner != .unit or option.owner.unit != attacker) continue;
        const printed = owners.printed(view, player, option.owner, option.ability).?;
        // Nobody is there to choose a payment.
        if (printed.cost) |cost| if (cost.amount != 0) continue;
        const written = reader.lookup(option.ability);
        const answer = written.answer orelse continue;
        if (written.check) |check| {
            if (check(reader, useOf(player, attacker, option.ability, trigger)) != null) continue;
        }
        var question: questions.Question = .{ .targeting_grant = .{
            .attacker = attacker,
            .target = target,
            .weapon = id,
        } };
        const holder: abilities.Holder = .{
            .owner = .{ .player = player, .owner = option.owner },
        };
        ask.answerAt(answer, reader, holder, &question);
        const keywords = try keywordsOf(reader.arena, question.targeting_grant);
        if (keywords.len == 0) continue;
        try found.append(reader.arena, .{ .ability = option.ability, .keywords = keywords });
    }
    if (found.items.len == 0) return &.{};
    const stats = try characteristics.weapon(reader, attacker, slot, target);
    if (weapon_keywords.has(stats.keywords, .instant)) return &.{};
    return found.items;
}

/// Uses the Reaction on the attack just started, as picking it in the window would.
pub fn use(
    exec: *Exec,
    ability: data.AbilityId,
    attack: Command.Attack,
    weapon: data.WeaponId,
) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(attack.unit).?;
    const trigger = triggerOf(attack.unit, weapon, attack.target);
    const held = useOf(unit.owner, attack.unit, ability, trigger);
    const written = exec.state.lookup(ability);
    assert(written.kind == .reaction);
    return use_file.payAndResolve(exec, held, attack.unit, &.{}, &.{});
}

fn triggerOf(attacker: ids.UnitId, weapon: data.WeaponId, target: ids.UnitId) Trigger {
    return .{ .attack_declared = .{ .unit = attacker, .weapon = weapon, .target = target } };
}

fn useOf(
    player: ids.PlayerId,
    attacker: ids.UnitId,
    ability: data.AbilityId,
    trigger: Trigger,
) abilities.Use {
    return .{
        .player = player,
        .owner = .{ .unit = attacker },
        .ability = ability,
        .acting_unit = null,
        .targets = &.{},
        .trigger = trigger,
    };
}

fn keywordsOf(
    arena: Allocator,
    grant: questions.TargetingGrant,
) Allocator.Error![]const effect.WeaponKeyword {
    var keywords: std.ArrayList(effect.WeaponKeyword) = .empty;
    if (grant.indirect_fire) try keywords.append(arena, .indirect_fire);
    if (grant.pinpoint) try keywords.append(arena, .pinpoint);
    if (grant.long_range_inches > 0) {
        try keywords.append(arena, .{ .long_range_inches = grant.long_range_inches });
    }
    return keywords.items;
}
