//! Terran abilities, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const abilities = @import("../abilities.zig");
const Ability = abilities.Ability;
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Question = @import("../rules/characteristics.zig").Question;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

/// How near the spotter a target must be for Coordinated Strike, in 1/100 inch.
const coordinated_strike_distance = 800;
/// How near the charged friend must be for Concussive Shells, in 1/100 inch.
const concussive_shells_distance = 800;

pub const a_13_flash_grenade_launcher = Ability.todo(.passive);
pub const additional_supply_depots = Ability.todo(.active);
pub const advanced_medic_facilities = Ability.todo(.passive);
pub const advanced_training = Ability.todo(.reaction);
pub const aftershock_rounds = Ability.todo(.passive);
pub const anti_armour_missile = Ability.todo(.active);
pub const ares_class_targeting_system = Ability.todo(.passive);
pub const armed_and_ready = Ability.todo(.active);
pub const battle_preparation = Ability.todo(.passive);
pub const combat_shield = Ability.todo(.active);
pub const commando_stimpack = Ability.todo(.active);
pub const comsat_station = Ability.todo(.active);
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
pub const corvid_reactor = Ability.todo(.passive);
pub const crystalline_alloy = Ability.todo(.reaction);
pub const deploy_auto_turret = Ability.todo(.active);
pub const explosive_shrapnel_shells = Ability.todo(.passive);
pub const field_repair = Ability.todo(.active);
pub const freedom_fighters = Ability.todo(.passive);
pub const ghost_visor = Ability.todo(.passive);
pub const go_go_go = Ability.todo(.active);
pub const grenades_frag = Ability.todo(.passive);
pub const griffin_support = Ability.todo(.active);
pub const head_shot = Ability.todo(.reaction);
pub const heavy_plating = Ability.todo(.passive);
pub const holo_decoy = Ability.todo(.active);
pub const infantry_armor = Ability.todo(.reaction);
pub const infantry_weapons = Ability.todo(.active);
pub const internal_tech_module = Ability.todo(.passive);
pub const kinetic_foam = Ability.todo(.passive);
pub const large = Ability.todo(.passive);
pub const laser_targeting_systems = Ability.todo(.passive);
pub const lets_have_a_blast = Ability.todo(.active);
pub const life_support = Ability.todo(.reaction);
pub const magrail_munitions = Ability.todo(.passive);
pub const mark_for_death = Ability.todo(.active);
pub const medpack = Ability.todo(.active);
pub const mode_transformation = Ability.todo(.active);
pub const operational_efficiency = Ability.todo(.passive);
pub const optical_flare = Ability.todo(.active);
pub const orders = Ability.todo(.active);
pub const phase_reactor_suit = Ability.todo(.active);
pub const point_blank = Ability.todo(.passive);
pub const pound_em_flat = Ability.todo(.active);
pub const raiders_roll = Ability.todo(.passive);
pub const rapid_ingress = Ability.todo(.active);
pub const rapid_reinforcements = Ability.todo(.passive);
pub const ready_for_dust_off = Ability.todo(.active);
pub const ready_for_pickup = Ability.todo(.active);
pub const scanner_sweep = Ability.todo(.active);
pub const seeker_missile = Ability.todo(.active);
pub const shaped_blast = Ability.todo(.reaction);
pub const slugthrower = Ability.todo(.passive);
pub const smart_shells = Ability.todo(.reaction);
pub const spec_ops_armour = Ability.todo(.active);
pub const stabilizer_medpacks = Ability.todo(.passive);
pub const stimpack = Ability.todo(.active);
pub const strap_in = Ability.todo(.active);
pub const super_stimpack = Ability.todo(.active);
pub const suppression_shells = Ability.todo(.reaction);
pub const tactical_retreat = Ability.todo(.active);
pub const tactical_stealth_suit = Ability.todo(.passive);
pub const target_lock = Ability.todo(.active);
pub const terran_tenacity = Ability.todo(.active);
pub const vehicle_plating = Ability.todo(.reaction);
pub const vehicle_weapons = Ability.todo(.active);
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
