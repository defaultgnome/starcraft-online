//! How ability code changes a game: every method emits events. Append-only (ADR-0001): never
//! change what a method means, add `name_v2` instead.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const hits_queue = @import("hits.zig");
const movement = @import("../actions/movement.zig");
const activation = @import("../flow/activation.zig");
const attack_hooks = @import("attack_hooks.zig");
const eligibility = @import("../query/eligibility.zig");
const cards_file = @import("cards.zig");
const charge_file = @import("../actions/charge.zig");
const close_combat = @import("../actions/close_combat.zig");
const geometry = @import("../geometry.zig");
const fire_wall = @import("fire_wall.zig");
const impact_file = @import("impact.zig");
const expiry = @import("expiry.zig");
const input_file = @import("input.zig");
const morph_file = @import("morph.zig");
const move_file = @import("move_directly.zig");
const notify_file = @import("notify.zig");
const order_file = @import("activation_order.zig");
const place_file = @import("place.zig");
const ranged_attack = @import("../actions/ranged_attack.zig");
const reserves_file = @import("reserves.zig");
const respawn_file = @import("respawn.zig");
const summon_file = @import("summon.zig");
const tokens_file = @import("tokens.zig");
const CardIndex = @import("../player.zig").CardIndex;
const ChoiceKind = @import("../decision.zig").ChoiceKind;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const stack = @import("../decision_stack.zig");
const statuses = @import("../statuses.zig");
const Rejection = @import("../rejection.zig").Rejection;
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const State = @import("../state.zig").State;
const token_file = @import("../token.zig");
const Token = token_file.Token;
const Trigger = @import("../trigger.zig").Trigger;

pub const Ctx = struct {
    /// What ability code can fail with: the game's own errors, and `Refused` once `refuse` has
    /// said why the command cannot be (`rejected`). A refused command is dropped whole.
    pub const Error = Exec.Error || error{Refused};

    /// For the hook files of `abilities/`. Ability files never touch it: they use the methods
    /// here and `reader`, and `authoring_test.zig` keeps them off it.
    exec: *Exec,
    reader: Reader,
    /// Whose ability is running, and which.
    player: ids.PlayerId,
    ability: data.AbilityId,
    /// The use being resolved, for `choose`; a trigger running an `on` gives one with no
    /// targets and no acting Unit.
    use: ?abilities.Use = null,
    /// The Resolution stack's length when the ability started running, kept across its
    /// Choices. Its HITS wait above whatever was there already (`hits.zig`).
    resolving_floor: usize,
    /// Why the ability was refused; written only by `refuse`. Whoever ran the ability
    /// (`use.run`) returns it as the command's answer.
    rejected: ?Rejection = null,
    /// How many Triggers deep the running code is (`notify.trigger_depth_max`).
    depth: u8 = 0,
    /// The `ability_resolved` Trigger due once the use is over; null for an `on`.
    resolved: ?Trigger.Ability = null,

    /// Refuses the command: the ability stops at the first refusal.
    pub fn refuse(ctx: *Ctx, why: Rejection) error{Refused} {
        ctx.rejected = why;
        return error.Refused;
    }

    pub const Choice = struct {
        player: ids.PlayerId,
        option_count: u8,
        default: u8,
        kind: ChoiceKind = .generic,
        /// Which of the ability's own steps the answer continues.
        stage: u8 = 0,
        /// How the chooser's view names each option. A Choice a player sees names them;
        /// `unnamed` is for tests.
        names: ChoiceNames = .unnamed,
    };

    /// HITS `count` (`damage`).
    pub const Hits = struct {
        unit: ids.UnitId,
        count: u8,
        damage: u8,
        /// DEBUFF Armour (X) while the Armour Rolls against these HITS are made.
        armour_debuff: u8 = 0,
    };

    pub fn before(ctx: *const Ctx, comptime version: RulesVersion) bool {
        return ctx.reader.before(version);
    }

    /// An Effect of the same source on the Unit is replaced (R-047), and a Status it granted
    /// goes with it. A Status grant gives the Status; a DEBUFF is a `debuff_received` Trigger.
    pub fn addEffect(ctx: *Ctx, unit: ids.UnitId, added: effect.Effect) Exec.Error!void {
        if (added.kind == .status_grant) {
            if (ctx.statusRefused(unit, added.kind.status_grant)) return;
        }
        // A Status held before its first grant is recorded as held besides it.
        if (added.kind == .status_grant) {
            const status = added.kind.status_grant;
            const plain = !expiry.granted(ctx.exec, unit, status);
            if (plain and ctx.reader.hasStatus(unit, status)) try ctx.keepStatus(unit, status);
        }
        try expiry.addEffect(ctx.exec, unit, added);
        switch (added.kind) {
            .status_grant => |status| {
                if (!ctx.reader.hasStatus(unit, status)) try ctx.setStatus(unit, status, true);
                if (status == .burrowed) try ctx.gainStatus(unit, .hidden);
            },
            .debuff, .weapon_debuff => try notify_file.fireFrom(ctx, .{ .debuff_received = .{
                .unit = unit,
                .source = added.source,
                .from_unit = added.from_unit,
            } }),
            else => {},
        }
    }

    /// A Status grant takes its Status with it, unless another grant holds it.
    pub fn removeEffect(ctx: *Ctx, unit: ids.UnitId, source: data.AbilityId) Exec.Error!void {
        try expiry.removeEffect(ctx.exec, unit, source);
    }

    /// Gaining BURROWED also gains HIDDEN (Part 11).
    pub fn addStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        if (ctx.statusRefused(unit, status)) return;
        const had = ctx.reader.hasStatus(unit, status);
        try ctx.gainStatus(unit, status);
        if (status == .burrowed and !had) try ctx.gainStatus(unit, .hidden);
    }

    /// Losing BURROWED also loses HIDDEN (Part 11).
    pub fn removeStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        try statuses.remove(ctx.exec, unit, status);
    }

    /// The Unit gains INFESTATION, "treated as a DEBUFF" for Special Abilities: a
    /// `debuff_received` Trigger, which Restoration answers (`common.zig`).
    pub fn infest(
        ctx: *Ctx,
        unit: ids.UnitId,
        source: data.AbilityId,
        from_unit: ?ids.UnitId,
    ) Exec.Error!void {
        try ctx.gainStatus(unit, .infestation);
        try notify_file.fireFrom(ctx, .{ .debuff_received = .{
            .unit = unit,
            .source = source,
            .from_unit = from_unit,
        } });
    }

    /// Dice the using player rolls; the faces live in the Exec's arena.
    pub fn rollD6(ctx: *Ctx, count: u8) Exec.Error![]const Event.DieFace {
        return ctx.exec.rollD6(count, ctx.player, .ability, null);
    }

    /// "Counts as activated this Phase" (R-055).
    pub fn markActivated(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        if (ctx.reader.activatedThisPhase(unit)) return;
        const phase = ctx.exec.view().phase;
        try ctx.exec.emit(.{ .activation_marked = .{ .unit = unit, .phase = phase } });
    }

    /// "Remove its Activation Marker" (R-055).
    pub fn clearActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        if (ctx.reader.unit(unit).activated_in == null) return;
        try ctx.exec.emit(.{ .activation_cleared = .{ .unit = unit } });
    }

    /// Removes no Model; it can end SHIELDED (R-078).
    pub fn nonLethalDamage(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        if (amount == 0) return;
        try ctx.exec.emit(.{ .damage_dealt = .{ .unit = unit, .amount = amount } });
        try ctx.exec.emit(.{ .damage_added = .{
            .unit = unit,
            .amount = amount,
            .non_lethal = true,
        } });
        const shield = ctx.reader.profile(unit).shield orelse return;
        if (ctx.reader.unit(unit).damage > shield) try ctx.removeStatus(unit, .shielded);
    }

    /// HEAL never restores SHIELDED.
    pub fn heal(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        const healed = @min(amount, ctx.reader.unit(unit).damage);
        if (healed == 0) return;
        try ctx.exec.emit(.{ .damage_removed = .{ .unit = unit, .amount = healed } });
    }

    /// Of the attack waiting on this Reaction; nothing when none has Damage still to total.
    pub fn reducePendingDamage(ctx: *Ctx, amount: u16) Exec.Error!void {
        const stage = sequence.waitingStage(ctx.exec) orelse return;
        // Between two pools nothing is pending: the next one is yet to be announced.
        if (stage == .announce) return;
        try sequence.reducePendingDamage(ctx.exec, amount);
    }

    pub fn addAttackDice(ctx: *Ctx, amount: i8) Exec.Error!void {
        return attack_hooks.addAttackDice(ctx, amount);
    }

    /// Queued: runs after `resolve` returns, in call order, with no roll to hit. Nothing
    /// happens to a Unit that is not on the battlefield.
    pub fn hits(ctx: *Ctx, queued: Hits) Exec.Error!void {
        if (queued.count == 0) return;
        const target = ctx.exec.view().findUnit(queued.unit) orelse return;
        if (!target.onBattlefield()) return;
        try hits_queue.queue(ctx.exec, ctx.resolving_floor, .{
            .source = if (ctx.use) |use| use.sourceUnit() else null,
            .ability = ctx.ability,
            .target = queued.unit,
            .count = queued.count,
            .damage = queued.damage,
            .armour_debuff = queued.armour_debuff,
        });
    }

    /// Asks a player; `then` gets the answer. Only while an ability is being used, resumed or
    /// run by a trigger, and only a `.generic` Choice: `step` routes the other kinds elsewhere.
    pub fn choose(ctx: *Ctx, asked: Choice, then: ChoiceFn) Exec.Error!void {
        std.debug.assert(asked.kind == .generic);
        std.debug.assert(asked.default < asked.option_count);
        const use = ctx.use.?;
        try stack.ask(ctx.exec, .{ .choice = .{
            .player = asked.player,
            .option_count = asked.option_count,
            .option_default = asked.default,
            .kind = asked.kind,
        } }, .{ .answer = .{ .ability = .{
            .player = use.player,
            .owner = use.owner,
            .ability = use.ability,
            .acting_unit = use.acting_unit,
            .targets = use.targets,
            .trigger = use.trigger,
            .option = use.option,
            .path = use.path,
            .paid = use.paid,
            .stage = asked.stage,
            .names = asked.names,
            .resolving_floor = @intCast(ctx.resolving_floor),
            .resolved = ctx.resolved,
            .then = .{ .choice = then },
        } } });
    }

    /// Once locked, the marker stays where it is until the Phase ends.
    pub fn claimFirstPlayer(ctx: *Ctx, player: ids.PlayerId, locked: bool) Exec.Error!void {
        if (ctx.exec.view().first_player_locked) return;
        try ctx.exec.emit(.{ .first_player_set = .{ .player = player, .locked = locked } });
    }

    /// Sets a token and returns its id. Past the soft limit of tokens in a game the command is
    /// refused; an ability that places one refuses earlier, with `tokens.refusal`.
    pub fn addToken(ctx: *Ctx, placed: Token.New) Error!u16 {
        const view = ctx.exec.view();
        if (view.tokens.len >= token_file.tokens_max) return ctx.refuse(.too_many_tokens);
        const id = view.token_id_next;
        const token: Token = .{
            .id = id,
            .kind = placed.kind,
            .owner = placed.owner,
            .from_unit = placed.from_unit,
            .circle = placed.circle,
            .stay_in_play = placed.stay_in_play,
            .displacement = placed.displacement,
            .survives_destruction = placed.survives_destruction,
            .ability = ctx.ability,
        };
        // R-148
        try ctx.exec.emit(.{ .token_added = tokens_file.underCardRules(view, token) });
        return id;
    }

    pub fn removeToken(ctx: *Ctx, id: u16) Exec.Error!void {
        const held = ctx.exec.view().findToken(id) orelse return;
        return tokens_file.remove(ctx.exec, held.*);
    }

    /// A Move Action that is not the Unit's Action (Go! Go! Go!), of at most `distance_max`
    /// (1/100 inch). A refused one emits nothing and refuses the whole command (`rejected`).
    pub fn performMove(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        distance_max: i32,
    ) Error!void {
        const refused = try movement.moveWithin(ctx.exec, unit, .{
            .unit = unit,
            .leader = path.leader,
            .to = path.to,
            .waypoints = path.waypoints,
            .followers = path.followers,
            .facing = path.facing,
            .follower_facings = path.follower_facings,
        }, @intCast(@max(distance_max, 0)));
        if (refused) |why| return ctx.refuse(why);
    }

    /// What a `ChoiceFn` or `InputFn` gets back.
    pub const Waiting = AbilityResolution;
    pub const Input = input_file.Input;
    pub const AttackModifiers = attack_hooks.AttackModifiers;
    pub const Charge = impact_file.Charge;
    pub const DirectMove = move_file.Move;
    pub const PlaceRule = place_file.Rule;
    pub const SetRule = summon_file.Rule;
    pub const Morph = morph_file.Morph;

    /// Asks for targets or a position; `then` gets the answer.
    pub fn askInput(ctx: *Ctx, asked: Input, then: InputFn) Exec.Error!void {
        return input_file.ask(ctx, asked, then);
    }

    /// A Move Action a card gives besides the Unit's own (Go! Go! Go!): it starts and resolves
    /// like any Action (R-100), and the Unit Turn stays where it was.
    pub fn extraMove(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        distance_max: i32,
    ) Error!void {
        return activation.extraMove(ctx, unit, path, distance_max);
    }

    /// "This Unit's Activation ends": its Action is spent, and the Activation ends once the
    /// command's Resolution resumes.
    pub fn endActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        if (!eligibility.actionTaken(ctx.exec.view(), unit)) {
            try activation.consumeAction(ctx.exec, unit);
        }
        try activation.endAfterAction(ctx.exec, unit);
    }

    /// A Close Combat Attack outside the Unit's Action (Proximity Detonation): every Model
    /// strikes `target`. A refused aim refuses the command.
    pub fn closeCombatAttack(ctx: *Ctx, unit: ids.UnitId, target: ids.UnitId) Error!void {
        const refused = try close_combat.strikeAt(ctx.exec, unit, target);
        if (refused) |why| return ctx.refuse(why);
    }

    /// A Ranged Attack outside the Unit's Activation (Overwatch): one Batch of loadout slot
    /// `weapon` at `target`, with no Unit Turn. A refused aim refuses the command.
    pub fn rangedAttack(ctx: *Ctx, unit: ids.UnitId, weapon: u8, target: ids.UnitId) Error!void {
        const refused = try ranged_attack.batch(ctx.exec, .{
            .unit = unit,
            .target = target,
            .weapon = weapon,
        });
        if (refused) |why| return ctx.refuse(why);
    }

    pub fn consumeAction(ctx: *Ctx) Exec.Error!void {
        return notify_file.consumeAction(ctx);
    }

    pub fn attackModifiers(ctx: *Ctx, modifiers: AttackModifiers) Exec.Error!void {
        return attack_hooks.attackModifiers(ctx, modifiers);
    }

    pub fn redirectAttack(ctx: *Ctx, unit: ids.UnitId) Error!void {
        return attack_hooks.redirectAttack(ctx, unit);
    }

    /// Damage outside an attack.
    pub fn damage(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        return attack_hooks.damage(ctx, unit, amount);
    }

    /// Damage outside an attack, after which the Unit loses `strips` if any of it landed.
    pub fn damageStripping(
        ctx: *Ctx,
        unit: ids.UnitId,
        amount: u16,
        strips: effect.StatusKind,
    ) Exec.Error!void {
        return attack_hooks.damageStripping(ctx, unit, amount, strips);
    }

    /// NON-LETHAL DAMAGE the target may roll Evade against when `source` is an enemy.
    pub fn nonLethalDamageFrom(
        ctx: *Ctx,
        source: ?ids.UnitId,
        unit: ids.UnitId,
        amount: u16,
    ) Exec.Error!void {
        return attack_hooks.nonLethalDamageFrom(ctx, source, unit, amount);
    }

    /// IMPACT on the Enemy Units the Unit is Engaged with, no Charge needed.
    pub fn impactEngaged(ctx: *Ctx, unit: ids.UnitId) Error!void {
        return impact_file.resolveOnEngaged(ctx, unit);
    }

    /// The IMPACT `fixed` gives, rolled for a Charge just made (Terran Charge).
    pub fn impactAfterCharge(
        ctx: *Ctx,
        charged: Event.ChargeDeclared,
        fixed: impact_file.Printed,
    ) Error!void {
        try impact_file.start(ctx.exec, .{
            .unit = charged.unit,
            .targets = charged.targets,
            .printed = fixed,
        }, &.{});
    }

    /// A Fire Wall token and the Unit that came near it: the token goes, the Unit takes HITS.
    pub fn burnFireWall(ctx: *Ctx, unit: ids.UnitId, token: Token) Error!void {
        try fire_wall.burn(ctx.exec, ctx.resolving_floor, unit, token);
    }

    pub fn declareCharge(ctx: *Ctx, charge: Charge) Error!void {
        return impact_file.declareCharge(ctx, charge);
    }

    /// Rolls `count` more dice into the Charge Roll a `charge_rolled` Reaction answers; the
    /// highest counts (R-103).
    pub fn addChargeDice(ctx: *Ctx, count: u8) Error!void {
        const refused = try charge_file.addDice(ctx.exec, ctx.player, count);
        if (refused) |why| return ctx.refuse(why);
    }

    pub fn moveDirectly(ctx: *Ctx, move: DirectMove) Exec.Error!void {
        return move_file.moveDirectly(ctx, move);
    }

    pub fn moveToken(ctx: *Ctx, id: u16, to: geometry.Circle) Exec.Error!void {
        return tokens_file.moveToken(ctx, id, to);
    }

    /// PLACE (X); `distance` in 1/100 inch.
    pub fn place(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        distance: i32,
        rule: PlaceRule,
    ) Error!void {
        return place_file.place(ctx, unit, path, distance, rule);
    }

    pub fn setAtToken(ctx: *Ctx, unit: ids.UnitId, token: u16) Error!void {
        return place_file.setAtToken(ctx, unit, token);
    }

    /// `setAtToken` with the Models where the player named them; `to` is the token's centre.
    pub fn setAtTokenAs(
        ctx: *Ctx,
        unit: ids.UnitId,
        token: u16,
        named: ?command.LeaderPath,
    ) Error!void {
        return place_file.setAtTokenAs(ctx, unit, token, named);
    }

    /// Deep Tunnel (R-145): the Models are where the player named them, in Coherency of the token.
    pub fn setNearToken(
        ctx: *Ctx,
        unit: ids.UnitId,
        token: u16,
        named: ?command.LeaderPath,
    ) Error!void {
        return place_file.setNearToken(ctx, unit, token, named);
    }

    /// Surprise! (R-199): sets `unit` with its Leading Model Within Coherency distance of a Model
    /// of `with`. Not a PLACE and not a move, as `setAtToken` is not.
    pub fn setInCoherency(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        with: ids.UnitId,
    ) Error!void {
        return place_file.setInCoherency(ctx, unit, path, with);
    }

    pub fn returnToReserves(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        return reserves_file.returnToReserves(ctx, unit);
    }

    pub fn respawn(ctx: *Ctx, unit: ids.UnitId, count: u8) Exec.Error!void {
        return respawn_file.respawn(ctx, unit, count);
    }

    pub fn summon(
        ctx: *Ctx,
        profile: data.UnitProfileId,
        parent: ids.UnitId,
        at: command.LeaderPath,
    ) Error!void {
        return summon_file.summon(ctx, profile, parent, at);
    }

    /// "Remove this Unit": a Summoned Unit leaves play, Destroyed by nothing.
    pub fn removeUnit(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        return summon_file.removeUnit(ctx, unit);
    }

    pub fn setUnit(
        ctx: *Ctx,
        profile: data.UnitProfileId,
        at: command.LeaderPath,
        rule: SetRule,
    ) Error!void {
        return summon_file.setUnit(ctx, profile, at, rule);
    }

    pub fn morph(ctx: *Ctx, morphed: Morph) Error!void {
        return morph_file.morph(ctx, morphed);
    }

    pub fn forceNextActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        return order_file.forceNextActivation(ctx, unit);
    }

    pub fn readyCard(
        ctx: *Ctx,
        player: ids.PlayerId,
        card: CardIndex,
        which: cards_file.Which,
    ) Error!void {
        return cards_file.readyCard(ctx, player, card, which);
    }

    /// R-111: a Biological Structure silently gains no BURROWED.
    fn statusRefused(ctx: *const Ctx, unit: ids.UnitId, status: effect.StatusKind) bool {
        return status == .burrowed and reserves_file.cannotBurrow(&ctx.reader, unit);
    }

    /// Gained while a grant is on the Unit, even one whose Status was lost (R-109), it is held
    /// besides the grant.
    fn gainStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        if (!ctx.reader.hasStatus(unit, status)) try ctx.setStatus(unit, status, true);
        if (expiry.granted(ctx.exec, unit, status)) try ctx.keepStatus(unit, status);
    }

    fn keepStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        if (expiry.heldBesides(ctx.exec, unit, status)) return;
        try ctx.setStatus(unit, status, true);
    }

    fn setStatus(
        ctx: *Ctx,
        unit: ids.UnitId,
        status: effect.StatusKind,
        on: bool,
    ) Exec.Error!void {
        try ctx.exec.emit(.{ .status_changed = .{ .unit = unit, .status = status, .on = on } });
    }
};

/// What hears the answer to a Choice an ability asked.
pub const ChoiceFn = *const fn (
    ctx: *Ctx,
    waiting: AbilityResolution,
    option: u8,
) Ctx.Error!void;

/// What hears the answer to an `ability_input` an ability asked.
pub const InputFn = *const fn (
    ctx: *Ctx,
    waiting: AbilityResolution,
    answer: command.Command.AbilityInput,
) Ctx.Error!void;

/// What a generic Choice's options are, for `GameView.choice_options`.
pub const ChoiceNames = enum {
    unnamed,
    /// Option n readies the nth Exhausted non-Unique Tactical Card (R-122).
    ready_card,
    /// Option 0 leaves the Unit of the trigger's Move where it is; option 1 returns it to Reserves.
    stay_or_return,
};

/// Asking says what hears the answer, so no ability can ask without one.
pub const Continuation = union(enum) {
    choice: ChoiceFn,
    input: InputFn,
};

/// An ability waiting on a Decision it asked for.
pub const AbilityResolution = struct {
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    acting_unit: ?ids.UnitId,
    targets: []const command.Target,
    trigger: ?Trigger = null,
    /// As in the `Use` that asked.
    option: u8 = 0,
    path: ?command.LeaderPath = null,
    paid: u8 = 0,
    /// Which of the ability's own steps comes next.
    stage: u8 = 0,
    /// How the Choice it asked names its options.
    names: ChoiceNames = .unnamed,
    /// `Ctx.resolving_floor` of the run that asked.
    resolving_floor: u8,
    /// `Ctx.resolved` of the run that asked.
    resolved: ?Trigger.Ability = null,
    /// What hears the answer.
    then: Continuation,
};

const Fixture = @import("fixture.zig").Fixture;

/// One Marine of player 1, in Reserves.
const marine_setup: @import("../setup.zig").Setup = .{
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &.{
        .{ .id = 1, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
    },
};

test "R-055 an Activation Marker is set and cleared, each once" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    try ctx.markActivated(1);
    try ctx.markActivated(1);
    try std.testing.expect(ctx.reader.activatedThisPhase(1));
    try ctx.clearActivation(1);
    try ctx.clearActivation(1);
    try std.testing.expect(!ctx.reader.activatedThisPhase(1));
    try std.testing.expectEqual(2, fixture.exec.events.items.len);
}

test "NON-LETHAL DAMAGE past the Shield ends SHIELDED, and HEAL does not restore it" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    fixture.state.public.units = &.{
        .{ .id = 1, .owner = 1, .profile = .zealot, .deployed = false, .models = &.{} },
    };
    var ctx = fixture.ctxOf(1, .stimpack);
    const shield = ctx.reader.profile(1).shield.?;
    try ctx.addStatus(1, .shielded);
    try ctx.nonLethalDamage(1, shield);
    try std.testing.expect(ctx.reader.hasStatus(1, .shielded));
    try ctx.nonLethalDamage(1, 1);
    try std.testing.expect(!ctx.reader.hasStatus(1, .shielded));
    try ctx.heal(1, 200);
    try std.testing.expectEqual(0, ctx.reader.unit(1).damage);
    try std.testing.expect(!ctx.reader.hasStatus(1, .shielded));
    const events = fixture.exec.events.items.len;
    try ctx.heal(1, 1);
    try ctx.nonLethalDamage(1, 0);
    try std.testing.expectEqual(events, fixture.exec.events.items.len);
}

test "a locked First Player Marker cannot be claimed again" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    try ctx.claimFirstPlayer(1, true);
    try ctx.claimFirstPlayer(0, false);
    try std.testing.expectEqual(1, fixture.state.public.first_player);
    try std.testing.expect(fixture.state.public.first_player_locked);
}

test "tokens are added up to the limit and removed once" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    const token: Token.New = .{
        .kind = .faction_indicator,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 100, .y = 100 }, .radius = 50 },
    };
    for (0..token_file.tokens_max) |_| _ = try ctx.addToken(token);
    try std.testing.expectEqual(token_file.tokens_max, fixture.state.public.tokens.len);
    try std.testing.expectError(error.Refused, ctx.addToken(token));
    try std.testing.expectEqual(.too_many_tokens, ctx.rejected.?);
    try std.testing.expectEqual(token_file.tokens_max, fixture.state.public.tokens.len);
    try ctx.removeToken(0);
    try ctx.removeToken(0);
    try std.testing.expectEqual(token_file.tokens_max - 1, fixture.state.public.tokens.len);
}

test {
    _ = @import("ctx_test.zig");
    // The hook files, so their tests run.
    _ = attack_hooks;
    _ = @import("arrival.zig");
    _ = cards_file;
    _ = impact_file;
    _ = expiry;
    _ = input_file;
    _ = morph_file;
    _ = move_file;
    _ = notify_file;
    _ = order_file;
    _ = place_file;
    _ = reserves_file;
    _ = respawn_file;
    _ = summon_file;
    _ = tokens_file;
}

test "every method of Ctx compiles" {
    std.testing.refAllDecls(Ctx);
}

test "effects are added, replaced by source and removed, each as an event" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    var buff: effect.Effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    };
    try ctx.addEffect(1, buff);
    buff.kind.buff.amount = 3;
    try ctx.addEffect(1, buff);
    try std.testing.expectEqual(1, ctx.reader.unit(1).effects.len);
    try std.testing.expectEqual(3, ctx.reader.findEffect(1, .stimpack).?.kind.buff.amount);
    try ctx.removeEffect(1, .stimpack);
    try ctx.removeEffect(1, .stimpack);
    try std.testing.expectEqual(0, ctx.reader.unit(1).effects.len);
    try std.testing.expectEqual(3, fixture.exec.events.items.len);
}

test "R-047 a Status grant replaced by another Effect of its source takes its Status" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    const grant: effect.Effect = .{ .source = .stimpack, .kind = .{ .status_grant = .hidden } };
    try ctx.addEffect(1, grant);
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    // Granted again, the Status stays.
    try ctx.addEffect(1, grant);
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    try ctx.addEffect(1, .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    });
    try std.testing.expectEqual(1, ctx.reader.unit(1).effects.len);
    try std.testing.expect(!ctx.reader.hasStatus(1, .hidden));
}

test "BURROWED brings HIDDEN and takes it away again" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    try ctx.addStatus(1, .burrowed);
    try std.testing.expect(ctx.reader.hasStatus(1, .burrowed));
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    try ctx.addStatus(1, .burrowed);
    try std.testing.expectEqual(2, fixture.exec.events.items.len);
    try ctx.removeStatus(1, .burrowed);
    try std.testing.expect(!ctx.reader.hasStatus(1, .hidden));
    try std.testing.expectEqual(4, fixture.exec.events.items.len);
}

test "HIDDEN from elsewhere stays when a Unit that is not BURROWED loses BURROWED" {
    var fixture: Fixture = undefined;
    try fixture.init(marine_setup);
    defer fixture.arena.deinit();
    var ctx = fixture.ctxOf(1, .stimpack);
    try ctx.addStatus(1, .hidden);
    try ctx.removeStatus(1, .burrowed);
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    try std.testing.expectEqual(1, fixture.exec.events.items.len);
}
