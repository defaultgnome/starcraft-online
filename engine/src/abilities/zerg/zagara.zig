//! Abilities the Zagara Unit prints, upgrades included: add one here.
//! Transfusion and Psionic Link, which Zagara also prints, are in `queen.zig`.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const characteristics = @import("../../rules/characteristics.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Broodmother's options, in the order its card lists them.
const brood_impact = 0;
const brood_critical = 1;
const brood_tough = 2;

// Broodmother's `ability_defined`: the option chosen and the Round it was chosen in.
const chosen_option = 0;
const chosen_round = 1;

pub const broodmother: Ability = .{
    .kind = .active,
    .option_count = 3,
    .check = broodmotherCheck,
    .resolve = broodmotherResolve,
    .answer = broodmotherAnswer,
};

/// R-121: not the effect this Zagara chose in the previous Round.
fn broodmotherCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const held = reader.findEffect(use.acting_unit.?, .broodmother) orelse return null;
    const chosen = held.kind.ability_defined;
    if (chosen[chosen_round] + 1 != reader.view.round) return null;
    return if (chosen[chosen_option] == use.option) .target_illegal else null;
}

/// R-136: to every friendly Unit on the battlefield now. Zagara's own Effect lasts the game, as
/// what R-121 remembers.
fn broodmotherResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const zagara = use.acting_unit.?;
    const chosen: [2]u32 = .{ use.option, ctx.reader.view.round };
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.units) |unit| {
        if (unit.owner != use.player or !unit.onBattlefield()) continue;
        try ctx.addEffect(unit.id, .{
            .source = .broodmother,
            .from_unit = zagara,
            .kind = .{ .ability_defined = chosen },
            .expires = if (unit.id == zagara) .end_of_game else .end_of_round,
        });
    }
}

/// R-136: the Size is the Unit's at each roll.
fn broodmotherAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    const chosen = held.effect.kind.ability_defined;
    if (chosen[chosen_round] != reader.view.round) return;
    const size = characteristics.size(reader, held.unit);
    switch (question.*) {
        .impact => |*asked| {
            if (chosen[chosen_option] != brood_impact or size != 1) return;
            if (asked.attacker == held.unit) asked.hit.addModifier(1);
        },
        .weapon => |*asked| {
            if (chosen[chosen_option] != brood_critical or size != 2) return;
            // A weapon asks its target's Effects too.
            if (asked.attacker == held.unit) asked.addKeyword(.{ .critical_hit = 1 });
        },
        .target_keywords => |*asked| {
            if (chosen[chosen_option] != brood_tough or size < 3) return;
            if (asked.defender == held.unit) asked.addTough(1);
        },
        else => {},
    }
}
