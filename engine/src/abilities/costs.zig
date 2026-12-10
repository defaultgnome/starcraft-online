//! What a use of an ability costs: its printed or variable cost, the reductions its Unit's
//! passives and Effects give, and the discounts the command names. The `unit` of these functions
//! is the one the use counts against, for an ability a card grants too (R-132).

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const ask = @import("../rules/ask.zig");
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
const command = @import("../command.zig");
const expiry = @import("expiry.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const notify = @import("notify.zig");
const owners = @import("owner.zig");
const payment = @import("payment.zig");
const reader_file = @import("reader.zig");
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Model = @import("../unit.zig").Model;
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

/// The reductions `unit`'s passives and Effects give. `targets` is null when not yet named.
fn reductions(
    reader: *const Reader,
    unit: ids.UnitId,
    use: abilities.Use,
    amount: u8,
    targets: ?[]const command.Target,
) questions.AbilityCost {
    var question = questionOf(unit, use, amount, targets);
    asking.ask(reader, unit, &question);
    // `ask` leaves out a Unit's own passives in Reserves, but one that lets it use the
    // ability there may price it too (Raiders Roll). Asked as `arrival.usableInReserves` asks.
    if (!reader.unit(unit).onBattlefield()) {
        asking.askOwn(reader, unit, &question);
    }
    return question.ability_cost;
}

fn questionOf(
    unit: ids.UnitId,
    use: abilities.Use,
    amount: u8,
    targets: ?[]const command.Target,
) questions.Question {
    return .{ .ability_cost = .{
        .unit = unit,
        .ability = use.ability,
        .cost = amount,
        .from_card = use.owner == .card,
        .targets = targets,
    } };
}

/// The price of `use`, with `paid` the cards and `discounts` what else the command names.
pub fn price(
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    printed: data.AbilityText,
    paid: []const CardIndex,
    discounts: []const command.Discount,
) Price {
    const amount = amountOf(reader.lookup(use.ability), reader, use, printed);
    const asked = amount orelse 1;
    var off: u8 = reductions(reader, unit, use, asked, use.targets).reduction;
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
            .card => |index| cardRefusal(reader, use, unit, index, asked, paid),
            .consume => |model| consumeRefusal(reader, use, unit, model, printed),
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
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    printed: data.AbilityText,
) bool {
    return affordableWith(reader, use, unit, printed, null);
}

/// `affordable` with the card `discount` named: it takes off 1 and pays nothing.
fn affordableWith(
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    printed: data.AbilityText,
    discount: ?CardIndex,
) bool {
    var left_out: [2]CardIndex = undefined;
    var count: usize = 0;
    if (use.owner == .card) {
        left_out[count] = use.owner.card;
        count += 1;
    }
    const amount = amountOf(reader.lookup(use.ability), reader, use, printed) orelse 1;
    var due = amount -| reductions(reader, unit, use, amount, null).reduction;
    if (discount) |index| {
        left_out[count] = index;
        count += 1;
        due -|= 1;
    }
    if (due > 0 and anyConsumable(reader, use, unit, printed)) due -= 1;
    return payment.affordable(reader.view, use.player, .{ .amount = due }, left_out[0..count]);
}

/// The Ready cards whose discount could be named with `use` (R-104): each may be named, and the
/// use is affordable with it. Empty when none is, or when reductions already cover a fixed cost.
pub fn discounters(
    arena: std.mem.Allocator,
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    printed: data.AbilityText,
) std.mem.Allocator.Error![]const CardIndex {
    var found: std.ArrayList(CardIndex) = .empty;
    const fixed = amountOf(reader.lookup(use.ability), reader, use, printed);
    const amount = fixed orelse 1;
    // As `price` has it: a fixed cost already covered by reductions takes no further discount.
    if (fixed != null and reductions(reader, unit, use, amount, null).reduction >= amount) {
        return &.{};
    }
    // Asked with no targets: a discount's answer reads none today, and the targets are not yet
    // named when abilities are listed.
    for (reader.view.players[use.player].cards, 0..) |_, index| {
        const card: CardIndex = @intCast(index);
        if (cardRefusal(reader, use, unit, card, amount, &.{}) != null) continue;
        if (!affordableWith(reader, use, unit, printed, card)) continue;
        try found.append(arena, card);
    }
    return found.items;
}

/// Uses up the "first ability" sources `unit` has, whether or not they took anything off
/// (R-132).
pub fn spend(
    exec: *Exec,
    use: abilities.Use,
    unit: ids.UnitId,
) Exec.Error!void {
    const reader = exec.reader();
    const asked = reductions(&reader, unit, use, use.paid, use.targets);
    for (asked.spends()) |spent| {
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
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    index: CardIndex,
    amount: u8,
    paid: []const CardIndex,
) ?Rejection {
    const view = reader.view;
    // A Reaction is the player's one already.
    if (reader.lookup(use.ability).kind == .reaction) return .reaction_used;
    const cards = view.players[use.player].cards;
    if (index >= cards.len or std.mem.findScalar(CardIndex, paid, index) != null) {
        return .payment_illegal;
    }
    if (use.owner == .card and use.owner.card == index) return .payment_illegal;
    // FAQ: an Exhausted card's abilities cannot be used.
    if (cards[index].exhausted) return .payment_illegal;
    const found = discountOn(reader, use, unit, index, amount) orelse
        return .payment_illegal;
    if (view.players[use.player].reaction_used) return .reaction_used;
    if (usedThisRound(view, use.player, found)) return .ability_used_up;
    return null;
}

/// The Reaction of the card that would take something off this use.
fn discountOn(
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    index: CardIndex,
    amount: u8,
) ?data.AbilityId {
    const held = reader.view.players[use.player].cards[index];
    for (owners.cardAbilities(reader.view.rules_version, held.card)) |text| {
        const written = reader.lookup(text.id);
        if (text.kind != .reaction or !written.implemented) continue;
        const answer = written.answer orelse continue;
        var question = questionOf(unit, use, amount, use.targets);
        const owner: command.AbilityOwner = .{ .card = index };
        ask.answerAt(
            answer,
            reader,
            .{ .owner = .{ .player = use.player, .owner = owner } },
            &question,
        );
        if (question.ability_cost.reduction > 0) return text.id;
    }
    return null;
}

/// The card ability whose discount `index` names; `price` has accepted it.
pub fn discountAbility(
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    index: CardIndex,
) data.AbilityId {
    return discountOn(reader, use, unit, index, @max(use.paid, 1)).?;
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
    reader: *const Reader,
    use: abilities.Use,
    unit: ids.UnitId,
    printed: data.AbilityText,
) bool {
    if (printed.cost == null or !reader.lookup(.consume).implemented) return false;
    return owners.printed(reader.view, use.player, .{ .unit = unit }, .consume) != null;
}

fn consumeRefusal(
    reader: *const Reader,
    use: abilities.Use,
    user: ids.UnitId,
    model: Event.ModelRef,
    printed: data.AbilityText,
) ?Rejection {
    if (!consumes(reader, use, user, printed)) return .payment_illegal;
    const unit = reader.view.findUnit(model.unit) orelse return .unit_not_found;
    if (unit.owner != use.player or !unit.onBattlefield()) return .target_illegal;
    if (model.model >= unit.models.len) return .target_illegal;
    // Neither the user nor a Unit the ability is aimed at may be consumed away.
    if (unit.models.len == 1) {
        if (model.unit == user) return .target_illegal;
        for (use.targets) |target| {
            if (target == .unit and target.unit == model.unit) return .target_illegal;
        }
    }
    if (reader.targetRefusal(.{ .unit = user }, model.unit, null, .{})) |why| return why;
    if (!modelNear(reader, user, unit.models[model.model])) return .target_out_of_range;
    return null;
}

fn anyConsumable(
    reader: *const Reader,
    use: abilities.Use,
    user: ids.UnitId,
    printed: data.AbilityText,
) bool {
    if (!consumes(reader, use, user, printed)) return false;
    for (reader.view.units) |unit| {
        if (!unit.onBattlefield()) continue;
        for (0..unit.models.len) |index| {
            const model: Event.ModelRef = .{ .unit = unit.id, .model = @intCast(index) };
            if (consumeRefusal(reader, use, user, model, printed) == null) return true;
        }
    }
    return false;
}

fn modelNear(reader: *const Reader, from: ids.UnitId, model: Model) bool {
    const circle = reader_file.circleOf(model);
    for (reader.unit(from).models) |own| {
        const near = reader_file.circleOf(own);
        if (geometry.circlesWithin(near, circle, consume_distance)) return true;
    }
    return false;
}
