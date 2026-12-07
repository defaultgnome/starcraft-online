//! Terran abilities, batch T1, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// How near the spotter a target must be for Coordinated Strike, in 1/100 inch.
const coordinated_strike_distance = 800;
/// How near the charged friend must be for Concussive Shells, in 1/100 inch.
const concussive_shells_distance = 800;

pub const a_13_flash_grenade_launcher = Ability.todo(.passive);
pub const advanced_medic_facilities: Ability = .{ .kind = .passive };
pub const anti_armour_missile = Ability.todo(.active);
pub const ares_class_targeting_system: Ability = .{ .kind = .passive };
pub const battle_preparation: Ability = .{ .kind = .passive };
pub const concussive_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_declared},
    .eligible = concussiveShellsEligible,
    .resolve = concussiveShellsResolve,
};
pub const coordinated_strike: Ability = .{
    .kind = .active,
    .check = coordinatedStrikeCheck,
    .resolve = coordinatedStrikeResolve,
    .answer = coordinatedStrikeAnswer,
};
pub const field_repair = Ability.todo(.active);
pub const go_go_go = Ability.todo(.active);
pub const heavy_plating = Ability.todo(.passive);
pub const kinetic_foam: Ability = .{ .kind = .passive };
pub const laser_targeting_systems: Ability = .{ .kind = .passive };
pub const life_support = Ability.todo(.reaction);
pub const medpack = Ability.todo(.active);
pub const mode_transformation = Ability.todo(.active);
pub const slugthrower = Ability.todo(.passive);
pub const stabilizer_medpacks = Ability.todo(.passive);
pub const super_stimpack = Ability.todo(.active);
pub const suppression_shells = Ability.todo(.reaction);
pub const terran_tenacity = Ability.todo(.active);
pub const veteran_of_tarsonis = Ability.todo(.passive);

/// An enemy charges the Marauders, or a friend Within 8" that they see (FAQ).
fn concussiveShellsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const marauders = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const charge = occasion.trigger.charge_declared;
    if (!reader.isEnemy(marauders, charge.unit)) return false;
    for (charge.targets) |target| {
        if (target == marauders) return true;
        if (reader.isEnemy(marauders, target)) continue;
        if (!reader.unitWithin(marauders, target, concussive_shells_distance)) continue;
        if (reader.unitVisible(marauders, target)) return true;
    }
    return false;
}

fn concussiveShellsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.trigger.?.charge_declared.unit, .{
        .source = .concussive_shells,
        .from_unit = use.owner.unit,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 2 } },
    });
}

/// A friendly Unit, not Engaged now (R-057); no range or Line of Sight.
fn coordinatedStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (reader.owner(friend) != use.player) return .target_illegal;
    if (!reader.onBattlefield(friend) or reader.engaged(friend)) return .target_illegal;
    return null;
}

fn coordinatedStrikeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .coordinated_strike,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// The Unit carrying the Effect spots for the Shock Cannon of the tank that made it.
fn coordinatedStrikeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner => return,
    };
    const origin = switch (question.*) {
        .range_origin => |*origin| origin,
        else => return,
    };
    if (origin.attacker != held.effect.from_unit) return;
    if (!std.mem.eql(u8, origin.weapon_name, "Shock Cannon")) return;
    origin.allowSpotter(held.unit, coordinated_strike_distance);
}
