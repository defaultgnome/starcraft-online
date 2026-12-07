//! What a use of an ability costs: its printed or variable cost, the reductions its Unit's
//! passives and Effects give, and the discounts the command names.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const command = @import("../command.zig");
const expiry = @import("expiry.zig");
const ids = @import("../ids.zig");
const owners = @import("owner.zig");
const payment = @import("payment.zig");
const reader_file = @import("reader.zig");
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const CardIndex = @import("../player.zig").CardIndex;

/// How near the Model Consume removes must be, in 1/100 inch.
const consume_distance = 400;

/// What the cards must still cover once every reduction is off.
pub const Price = union(enum) {
    refused: Rejection,
    due: struct {
        /// For `payment.check`.
        cost: ?data.AbilityText.Cost,
        /// `Use.paid`: the cost before reductions, or all that was spent on an "X".
        paid: u8,
    },
};

/// The cost before reductions; null for an "X" the player chooses by what they spend.
pub fn amountOf(
    written: abilities.Ability,
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
) ?u8 {
    if (written.cost) |cost| return cost(reader, use);
    return switch (printed.cost orelse return 0) {
        .amount => |amount| amount,
        .variable => null,
    };
}

/// The reductions the Unit's passives and Effects give a Special Ability it prints. A card's
/// ability is not the Unit's, so nothing reduces it. `targets` is null when not yet named.
pub fn reductions(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    amount: u8,
    targets: ?[]const command.Target,
) characteristics.AbilityCost {
    var question: characteristics.Question = .{ .ability_cost = .{
        .unit = switch (owner) {
            .unit => |id| id,
            .card => null,
        },
        .ability = ability,
        .cost = amount,
        .targets = targets,
    } };
    if (owner == .unit) characteristics.askWith(lookup, reader, owner.unit, &question);
    return question.ability_cost;
}

/// The price of `use`, with `paid` the cards and `discounts` what else the command names.
pub fn price(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
    paid: []const CardIndex,
    discounts: []const command.Discount,
) Price {
    const amount = amountOf(lookup(use.ability), reader, use, printed);
    const asked = amount orelse 1;
    const passive = reductions(lookup, reader, use.owner, use.ability, asked, use.targets);
    var off: u8 = passive.reduction;
    var named: std.EnumSet(std.meta.Tag(command.Discount)) = .empty;
    for (discounts) |discount| {
        // One card, as each is the player's Reaction (R-104), and one Model.
        if (named.contains(discount)) {
            return .{ .refused = if (discount == .card) .reaction_used else .payment_illegal };
        }
        named.insert(discount);
        // A discount that would take nothing off is not spent.
        if (amount != null and off >= asked) return .{ .refused = .payment_illegal };
        const refused = switch (discount) {
            .card => |index| cardRefusal(lookup, reader, use, index, asked, paid),
            .consume => |model| consumeRefusal(lookup, reader, use, model, printed),
        };
        if (refused) |why| return .{ .refused = why };
        off +|= 1;
    }
    const fixed = amount orelse {
        var spent: u32 = off;
        for (paid) |index| spent += payment.resourceAt(reader.view, use.player, index);
        const cost: data.AbilityText.Cost = if (paid.len == 0 and off > 0)
            .{ .amount = 0 }
        else
            .variable;
        return .{ .due = .{ .cost = cost, .paid = std.math.lossyCast(u8, spent) } };
    };
    return .{ .due = .{ .cost = .{ .amount = fixed -| off }, .paid = fixed } };
}

/// Whether the player's Ready cards cover the cost after the reductions and a Consume. A named
/// card discount is left out: the card takes off 1 and would otherwise pay at least 1.
pub fn affordable(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
) bool {
    const used_card = switch (use.owner) {
        .card => |index| index,
        .unit => null,
    };
    const amount = amountOf(lookup(use.ability), reader, use, printed) orelse 1;
    const passive = reductions(lookup, reader, use.owner, use.ability, amount, null);
    var due = amount -| passive.reduction;
    if (due > 0 and anyConsumable(lookup, reader, use, printed)) due -= 1;
    return payment.affordable(reader.view, use.player, .{ .amount = due }, used_card);
}

/// Uses up the "first ability" sources that reduced `use`.
pub fn spend(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    use: abilities.Use,
) Exec.Error!void {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const asked = reductions(lookup, &reader, use.owner, use.ability, use.paid, use.targets);
    for (asked.spends()) |spent| {
        const unit = use.owner.unit;
        // Through `expiry`, so that a Status the source granted never outlives it.
        const lasts = spent.lasts orelse {
            try expiry.removeEffect(exec, unit, spent.source);
            continue;
        };
        try expiry.addEffect(exec, unit, .{
            .source = spent.source,
            .from_unit = unit,
            .kind = .{ .ability_defined = .{ 0, 0 } },
            .expires = lasts,
        });
    }
}

/// R-104: a card that discounts is a Reaction named with the use, once per Round, not Exhausted.
fn cardRefusal(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    index: CardIndex,
    amount: u8,
    paid: []const CardIndex,
) ?Rejection {
    const view = reader.view;
    const unit = switch (use.owner) {
        .unit => |id| id,
        .card => return .payment_illegal,
    };
    const cards = view.players[use.player].cards;
    if (index >= cards.len or std.mem.findScalar(CardIndex, paid, index) != null) {
        return .payment_illegal;
    }
    // FAQ: an Exhausted card's abilities cannot be used.
    if (cards[index].exhausted) return .payment_illegal;
    const found = discountOn(lookup, reader, use, unit, index, amount) orelse
        return .payment_illegal;
    if (view.players[use.player].reaction_used) return .reaction_used;
    if (usedThisRound(view, use.player, found)) return .ability_used_up;
    return null;
}

/// The Reaction of the card that would take something off this use.
fn discountOn(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    index: CardIndex,
    amount: u8,
) ?data.AbilityId {
    const held = reader.view.players[use.player].cards[index];
    for (owners.cardAbilities(reader.view.rules_version, held.card)) |text| {
        const written = lookup(text.id);
        if (text.kind != .reaction or !written.implemented) continue;
        const answer = written.answer orelse continue;
        var question: characteristics.Question = .{ .ability_cost = .{
            .unit = unit,
            .ability = use.ability,
            .cost = amount,
            .targets = use.targets,
        } };
        const owner: command.AbilityOwner = .{ .card = index };
        answer(reader, .{ .owner = .{ .player = use.player, .owner = owner } }, &question);
        if (question.ability_cost.reduction > 0) return text.id;
    }
    return null;
}

/// The card ability whose discount `index` names; `price` has accepted it.
pub fn discountAbility(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    index: CardIndex,
) data.AbilityId {
    return discountOn(lookup, reader, use, use.owner.unit, index, @max(use.paid, 1)).?;
}

fn usedThisRound(view: *const GameView, player: ids.PlayerId, ability: data.AbilityId) bool {
    for (view.units) |unit| {
        if (unit.owner != player) continue;
        if (std.mem.findScalar(data.AbilityId, unit.used_round, ability) != null) return true;
    }
    return false;
}

/// Consume: "When this Unit resolves a Special Ability that costs BM".
fn consumes(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
) bool {
    if (use.owner != .unit or printed.cost == null) return false;
    if (!lookup(.consume).implemented) return false;
    return owners.printed(reader.view, use.player, use.owner, .consume) != null;
}

fn consumeRefusal(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    model: @import("../event.zig").Event.ModelRef,
    printed: data.AbilityText,
) ?Rejection {
    if (!consumes(lookup, reader, use, printed)) return .payment_illegal;
    const unit = reader.view.findUnit(model.unit) orelse return .unit_not_found;
    if (unit.owner != use.player or !unit.onBattlefield()) return .target_illegal;
    if (model.model >= unit.models.len) return .target_illegal;
    // Neither the user nor a Unit the ability is aimed at may be consumed away.
    if (unit.models.len == 1) {
        if (model.unit == use.owner.unit) return .target_illegal;
        for (use.targets) |target| {
            if (target == .unit and target.unit == model.unit) return .target_illegal;
        }
    }
    if (reader.targetRefusal(use.owner, model.unit, null, .{})) |why| return why;
    if (!modelNear(reader, use.owner.unit, unit.models[model.model])) {
        return .target_out_of_range;
    }
    return null;
}

fn anyConsumable(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
) bool {
    if (!consumes(lookup, reader, use, printed)) return false;
    for (reader.view.units) |unit| {
        if (!unit.onBattlefield()) continue;
        for (0..unit.models.len) |index| {
            const model: @import("../event.zig").Event.ModelRef = .{
                .unit = unit.id,
                .model = @intCast(index),
            };
            if (consumeRefusal(lookup, reader, use, model, printed) == null) return true;
        }
    }
    return false;
}

fn modelNear(reader: *const Reader, from: ids.UnitId, model: @import("../unit.zig").Model) bool {
    const geometry = @import("../geometry.zig");
    const circle = reader_file.circleOf(model);
    for (reader.unit(from).models) |own| {
        const near = reader_file.circleOf(own);
        if (geometry.circlesWithin(near, circle, consume_distance)) return true;
    }
    return false;
}
