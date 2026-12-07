//! Reactions to `attack_declared` that change what a Ranged Attack may be aimed at (Smart
//! Shells, Shaped Blast). Targeting runs before any window opens, so it asks them here, and a
//! Batch whose command names one uses it as it is declared.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const effect = @import("../effect.zig");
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
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error![]const Grant {
    const unit = reader.unit(attacker);
    const model_count: u8 = @intCast(@min(unit.models.len, std.math.maxInt(u8)));
    const carried = loadout.loadout(reader.profile(attacker), unit.upgrades, model_count);
    if (weapon >= carried.count or reader.view.findUnit(target) == null) return &.{};
    const slot = &carried.weapons[weapon];
    const name = slot.weapon.name;
    const trigger = triggerOf(attacker, name, target);
    const player = unit.owner;
    const view = reader.view;
    const options = try listing.reactionsWith(lookup, reader.arena, view, player, trigger);
    var found: std.ArrayList(Grant) = .empty;
    for (options) |option| {
        if (option.owner != .unit or option.owner.unit != attacker) continue;
        const printed = owners.printed(view, player, option.owner, option.ability).?;
        // Nobody is there to choose a payment.
        if (printed.cost) |cost| if (cost.amount != 0) continue;
        const written = lookup(option.ability);
        const answer = written.answer orelse continue;
        if (written.check) |check| {
            if (check(reader, useOf(player, attacker, option.ability, trigger)) != null) continue;
        }
        var question: characteristics.Question = .{ .targeting_grant = .{
            .attacker = attacker,
            .target = target,
            .weapon_name = name,
        } };
        const holder: abilities.Holder = .{
            .owner = .{ .player = player, .owner = option.owner },
        };
        answer(reader, holder, &question);
        const keywords = try keywordsOf(reader.arena, question.targeting_grant);
        if (keywords.len == 0) continue;
        try found.append(reader.arena, .{ .ability = option.ability, .keywords = keywords });
    }
    if (found.items.len == 0) return &.{};
    const stats = try characteristics.weaponWith(lookup, reader, attacker, slot, target);
    for (stats.keywords) |keyword| if (keyword == .instant) return &.{};
    return found.items;
}

/// Uses the Reaction on the attack just started, as picking it in the window would.
pub fn use(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    ability: data.AbilityId,
    attack: Command.Attack,
    weapon: []const u8,
) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(attack.unit).?;
    const trigger = triggerOf(attack.unit, weapon, attack.target);
    const held = useOf(unit.owner, attack.unit, ability, trigger);
    const written = lookup(ability);
    assert(written.kind == .reaction);
    return use_file.payAndResolve(lookup, exec, held, attack.unit, &.{}, &.{});
}

fn triggerOf(attacker: ids.UnitId, weapon: []const u8, target: ids.UnitId) Trigger {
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
    grant: characteristics.TargetingGrant,
) Allocator.Error![]const effect.WeaponKeyword {
    var keywords: std.ArrayList(effect.WeaponKeyword) = .empty;
    if (grant.indirect_fire) try keywords.append(arena, .indirect_fire);
    if (grant.pinpoint) try keywords.append(arena, .pinpoint);
    if (grant.long_range_inches > 0) {
        try keywords.append(arena, .{ .long_range_inches = grant.long_range_inches });
    }
    return keywords.items;
}
