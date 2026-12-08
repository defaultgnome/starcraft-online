//! Zerg abilities, batch Z7, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const data = @import("data");
const abilities = @import("../../abilities.zig");
const content = @import("../../content.zig");
const ids = @import("../../ids.zig");
const lists = @import("../../lists.zig");
const supply = @import("../../rules/supply.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// MORPH (Ravager) 1: the Ravager is one Model.
const ravager_models = 1;

// Blocked (D12): no Unit profile for the Omega Worm it sets, nor for the Structure ability the
// Worm keeps.
pub const omega_network = Ability.todo(.active);
/// The command names the Model that leaves as its target, and where the Ravager is set as its
/// path.
pub const ravager_morph: Ability = .{
    .kind = .active,
    .takes_path = true,
    .open_aim = true,
    .gate = morphGate,
    .check = morphCheck,
    .resolve = morphResolve,
};
// Blocked (D12): no Unit profile for the Roachling it SUMMONs.
pub const roachling_infestation = Ability.todo(.active);

fn morphGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const profile = reader.profile(use.acting_unit.?);
    // R-165
    if ((profile.variant_of orelse profile.id) != .roach) return .target_illegal;
    const available = supply.availableSupply(reader, use.player) orelse return null;
    const ravager = content.unitProfile(reader.view.rules_version, .ravager);
    if (lists.bracketSupply(ravager, ravager_models) > available) return .not_enough_supply;
    return null;
}

/// Whether the Ravager may stand where the path says is `Ctx.morph`'s to judge.
fn morphCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (morphGate(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return if (removedModel(use) == null) .target_illegal else null;
}

fn morphResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    // A refusal drops the whole command (`Ctx.rejected`).
    _ = try ctx.morph(.{
        .unit = use.acting_unit.?,
        .profile = data.UnitProfileId.ravager,
        .removed = &.{removedModel(use).?},
        .at = use.path.?,
    });
}

/// The one target, a Model of the active Unit.
fn removedModel(use: abilities.Use) ?ids.ModelIndex {
    if (use.targets.len != 1 or use.targets[0] != .model) return null;
    const model = use.targets[0].model;
    return if (model.unit == use.acting_unit.?) model.model else null;
}
