//! Guesses at a command for the Decision on top, from the view and the same queries the browser
//! asks. A guess may be illegal: `step` has to refuse it cleanly.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const Command = engine.Command;
const GameView = engine.GameView;
const Point = engine.geometry.Point;
const UnitId = engine.UnitId;
const Unit = engine.Unit;
const Discount = @typeInfo(@FieldType(Command.UseAbility, "discounts")).pointer.child;

// Lengths are in hundredths of an inch.
/// How far a guess strays from where it aims.
const aim_jitter = 150;
/// How far a charge guess strays from the enemy Model it aims beside.
const charge_jitter = 220;
const deploy_depth_max = 700;
const move_length_min = 200;
const move_length_max = 650;
/// Enemies this near are guessed at in close combat.
const close_combat_reach = 400;
const close_ranks_length = 150;
/// Hard limit: weapon slots asked about; the queries refuse the first slot a loadout lacks.
const weapon_slot_count_max = 8;

pub const Guess = struct {
    /// Reset between turns: every guess of a turn and its slices live here.
    arena: std.mem.Allocator,
    random: std.Random,
    view: *const GameView,

    /// For the player the top Decision names.
    pub fn command(guess: *const Guess) !Command {
        return switch (guess.view.decisionTop().?) {
            .activation => |turn| guess.activation(turn.player),
            .unit_turn => |turn| guess.unitTurn(turn),
            .reaction_window => |window| guess.reaction(window.player, window.trigger),
            .choice => |choice| .{ .choose = .{ .option = guess.below(choice.option_count) } },
            .draft_pick => |draft| .{
                .draft_pick = .{ .option = guess.below(draft.option_count) },
            },
            .charge_move => |move| guess.chargeMove(move.unit, move.distance),
            .casualties => |casualties| guess.removal(casualties),
            // Nothing pushes it yet.
            .ability_input => .timeout,
            .displacement => |moved| guess.displace(moved),
        };
    }

    /// A command that need not make any sense, to try the checks at the trust boundary.
    pub fn garbage(guess: *const Guess) !Command {
        const unit: UnitId = guess.random.uintAtMost(u8, @intCast(guess.view.units.len + 1));
        const way: Command.UnitPath = .{
            .unit = unit,
            .to = guess.anywhere(),
            .waypoints = try guess.points(guess.random.uintAtMost(u8, 40)),
            .leader = guess.random.int(u8) % 32,
            .from = if (guess.random.boolean()) guess.anywhere() else null,
            .followers = try guess.points(guess.random.uintAtMost(u8, 3)),
            .via = guess.garbageVia(unit),
            .facing = guess.facing(),
            .follower_facings = try guess.facings(guess.random.uintAtMost(u8, 3)),
        };
        return switch (guess.random.uintLessThan(u8, 13)) {
            0 => .{ .deploy = way },
            1 => .{ .move = way },
            2 => .{ .disengage = way },
            3 => .{ .run = way },
            4 => .{ .ranged_attack = try guess.garbageAttack(unit) },
            5 => .{ .close_combat_attack = try guess.garbageAttack(unit) },
            6 => .{ .declare_charge = .{
                .unit = unit,
                .targets = try guess.unitIds(guess.random.uintAtMost(u8, 10)),
                .leader = guess.random.int(u8) % 32,
                .nominated = try guess.modelIndexes(),
            } },
            7 => .{ .charge_move = .{
                .to = guess.anywhere(),
                .followers = way.followers,
                .facing = way.facing,
                .follower_facings = way.follower_facings,
                .impact = try guess.impactDice(),
            } },
            8 => .{ .remove_casualties = .{ .models = try guess.modelIndexes() } },
            9 => .{ .mission_action = .{
                .unit = unit,
                .marker = guess.random.int(u8) % 8,
                .kind = guess.random.enumValue(Command.MissionAction.Kind),
            } },
            10 => .{ .use_ability = .{
                .unit = unit,
                .owner = guess.garbageOwner(unit),
                .ability = guess.random.enumValue(data.AbilityId),
                .targets = try guess.targets(),
                .payment = try guess.payment(),
            } },
            12 => .{ .displace = .{ .to = guess.displaceAim(unit) } },
            else => .{ .react = .{
                .unit = unit,
                .ability = guess.random.enumValue(data.AbilityId),
                .targets = try guess.targets(),
                .payment = try guess.payment(),
            } },
        };
    }

    /// Mostly an aim near the Leading Model the thing is set beside; sometimes the clock's.
    fn displace(guess: *const Guess, moved: engine.Decision.Displacement) Command {
        if (guess.chance(25)) return .timeout;
        return .{ .displace = .{ .to = guess.displaceAim(moved.unit) } };
    }

    /// Near a Model of the Unit, anywhere on the map, or far past the range of a sane map.
    fn displaceAim(guess: *const Guess, unit: UnitId) engine.geometry.Point {
        if (guess.chance(10)) return .{
            .x = guess.random.int(i32),
            .y = guess.random.int(i32),
        };
        const models = if (guess.view.findUnit(unit)) |held| held.models else &.{};
        if (models.len == 0 or guess.chance(20)) return guess.anywhere();
        const near = guess.pick(engine.Model, models).position;
        return .{
            .x = near.x + guess.random.intRangeAtMost(i32, -300, 300),
            .y = near.y + guess.random.intRangeAtMost(i32, -300, 300),
        };
    }

    fn activation(guess: *const Guess, player: engine.PlayerId) !Command {
        if (guess.chance(5)) return .pass;
        var ready: std.ArrayList(UnitId) = .empty;
        for (guess.view.units) |unit| {
            if (unit.owner != player) continue;
            if (engine.legalActions(guess.view, unit.id).len == 0) continue;
            try ready.append(guess.arena, unit.id);
        }
        if (ready.items.len == 0) return .pass;
        return guess.act(guess.pick(UnitId, ready.items));
    }

    fn unitTurn(guess: *const Guess, turn: engine.Decision.UnitTurn) !Command {
        if (turn.stage != .before_action and guess.chance(40)) return .end_activation;
        if (engine.legalActions(guess.view, turn.unit).len == 0) {
            if (guess.chance(50)) return guess.ability(turn.unit);
            return .end_activation;
        }
        return guess.act(turn.unit);
    }

    fn act(guess: *const Guess, id: UnitId) !Command {
        const legal = engine.legalActions(guess.view, id);
        if (guess.chance(10)) return guess.ability(id);
        var kind = guess.pick(engine.ActionKind, legal);
        // Holding gets a game nowhere, so it is picked half as often.
        if (kind == .hold) kind = guess.pick(engine.ActionKind, legal);
        const unit = guess.view.findUnit(id).?;
        return switch (kind) {
            .deploy => guess.deploy(unit),
            .move => .{ .move = try guess.path(unit) },
            .run => .{ .run = try guess.path(unit) },
            .disengage => .{ .disengage = try guess.path(unit) },
            .hold, .close_ranks => .{ .hold = .{ .unit = id } },
            // `legalActions` never lists it: it is an ability's, not the Phase's.
            .ability => unreachable,
            .ranged_attack => guess.rangedAttack(id),
            .charge => guess.declareCharge(unit),
            .close_combat_attack => guess.closeCombat(unit),
            .sabotage => .{ .mission_action = .{
                .unit = id,
                .marker = guess.below(@intCast(guess.view.markers.len)),
                .kind = if (guess.random.boolean()) .sabotage_up else .sabotage_down,
            } },
            .gather => .{ .mission_action = .{
                .unit = id,
                .marker = guess.below(@intCast(guess.view.markers.len)),
                .kind = .gather,
            } },
        };
    }

    /// From just outside one of the owner's Entry Edges, inward towards the middle.
    fn deploy(guess: *const Guess, unit: *const Unit) !Command {
        const card = &data.deployment_cards[@backingInt(guess.view.deployment.?)];
        var edges: std.ArrayList(data.DeploymentCard.EntryEdge) = .empty;
        for (card.entry_edges) |edge| {
            if (edge.colour != guess.view.players[unit.owner].colour.?) continue;
            try edges.append(guess.arena, edge);
        }
        const edge = guess.pick(data.DeploymentCard.EntryEdge, edges.items);
        const stretch = engine.geometry.measure.entryStretch(&guess.view.map, edge);
        const profile = &data.units[@backingInt(unit.profile)];
        const radius = engine.geometry.baseRadiusFromMillimetres(profile.base_diameter_mm);
        const depth = guess.random.intRangeAtMost(i32, radius + 1, deploy_depth_max);
        const across = stretch.a.y == stretch.b.y;
        var from = stretch.a;
        var to = stretch.a;
        if (across) {
            from.x = guess.random.intRangeAtMost(i32, stretch.a.x, stretch.b.x);
            from.y = if (stretch.a.y == 0) -radius else stretch.a.y + radius;
            to = .{ .x = from.x, .y = if (stretch.a.y == 0) depth else stretch.a.y - depth };
        } else {
            from.y = guess.random.intRangeAtMost(i32, stretch.a.y, stretch.b.y);
            from.x = if (stretch.a.x == 0) -radius else stretch.a.x + radius;
            to = .{ .x = if (stretch.a.x == 0) depth else stretch.a.x - depth, .y = from.y };
        }
        return .{ .deploy = .{ .unit = unit.id, .from = from, .to = to } };
    }

    /// Mostly towards an enemy or a Mission Marker; sometimes any cell the move can reach.
    fn path(guess: *const Guess, unit: *const Unit) !Command.UnitPath {
        var way = try guess.pathTo(unit);
        way.facing = guess.facing();
        return way;
    }

    fn pathTo(guess: *const Guess, unit: *const Unit) !Command.UnitPath {
        const leader = guess.below(@intCast(unit.models.len));
        const start = unit.models[leader].position;
        if (guess.chance(5)) return .{ .unit = unit.id, .leader = leader, .to = start };
        if (guess.chance(15)) {
            const to = try guess.reachable(unit.id, leader) orelse start;
            return .{ .unit = unit.id, .leader = leader, .to = to };
        }
        const goal = if (guess.chance(60))
            guess.enemyPosition(unit.owner) orelse guess.anywhere()
        else
            guess.view.markers[guess.below(@intCast(guess.view.markers.len))].position;
        const to = guess.towards(start, goal, guess.random.intRangeAtMost(
            i32,
            move_length_min,
            move_length_max,
        ));
        return .{ .unit = unit.id, .leader = leader, .to = to };
    }

    fn reachable(guess: *const Guess, unit: UnitId, leader: u8) !?Point {
        const asked: engine.query.Reach = .{
            .unit = unit,
            .leader = leader,
            .facing = guess.facing(),
        };
        const shading = engine.query.moveReach(guess.arena, guess.view, asked) catch |err|
            switch (err) {
                // No Speed, or more ground than one shading covers.
                error.UnitCannotMove, error.DistanceTooLong => return null,
                else => return err,
            };
        var cells: std.ArrayList(u32) = .empty;
        for (shading.cells, 0..) |cell, index| {
            if (cell == '#') try cells.append(guess.arena, @intCast(index));
        }
        if (cells.items.len == 0) return null;
        const cell = guess.pick(u32, cells.items);
        const step: i32 = @intCast(shading.step);
        return .{
            .x = shading.first.x + @as(i32, @intCast(cell % shading.columns)) * step,
            .y = shading.first.y + @as(i32, @intCast(cell / shading.columns)) * step,
        };
    }

    fn rangedAttack(guess: *const Guess, unit: UnitId) !Command {
        var found: std.ArrayList(Command.Attack) = .empty;
        var weapon: u8 = 0;
        while (weapon < weapon_slot_count_max) : (weapon += 1) {
            const query = engine.query;
            const options = query.validTargets(guess.arena, guess.view, unit, weapon) catch |err|
                switch (err) {
                    // Past the loadout's last slot.
                    error.UnknownWeapon => break,
                    else => return err,
                };
            for (options) |option| {
                const attack: Command.Attack = .{
                    .unit = unit,
                    .weapon = weapon,
                    .target = option.unit,
                };
                try found.append(guess.arena, attack);
            }
        }
        if (found.items.len == 0) return .{ .run = try guess.path(guess.view.findUnit(unit).?) };
        return .{ .ranged_attack = guess.pick(Command.Attack, found.items) };
    }

    fn declareCharge(guess: *const Guess, unit: *const Unit) !Command {
        const found = try engine.query.chargeTargets(guess.arena, guess.view, unit.id);
        if (found.len == 0) return .{ .run = try guess.path(unit) };
        const named = try guess.arena.dupe(UnitId, found);
        guess.random.shuffle(UnitId, named);
        const count: usize = if (named.len > 1 and guess.chance(20)) 2 else 1;
        const nominated = try guess.arena.alloc(engine.ModelIndex, count);
        for (nominated, named[0..count]) |*model, target| {
            model.* = guess.below(@intCast(guess.view.findUnit(target).?.models.len));
        }
        return .{ .declare_charge = .{
            .unit = unit.id,
            .targets = named[0..count],
            .leader = guess.below(@intCast(unit.models.len)),
            .nominated = if (guess.chance(20)) nominated else &.{},
        } };
    }

    /// Beside an enemy Model, near enough to Engage it.
    fn chargeMove(guess: *const Guess, id: UnitId, distance: u32) !Command {
        if (guess.chance(5)) return .timeout;
        const unit = guess.view.findUnit(id).?;
        const start = unit.models[0].position;
        // The nearest enemy Model is most likely the one declared.
        var goal = guess.enemyPosition(unit.owner) orelse return .timeout;
        for (guess.view.units) |other| {
            if (other.owner == unit.owner or !other.onBattlefield()) continue;
            for (other.models) |model| {
                if (squared(start, model.position) < squared(start, goal)) goal = model.position;
            }
        }
        var to = goal;
        to.x += guess.random.intRangeAtMost(i32, -charge_jitter, charge_jitter);
        to.y += guess.random.intRangeAtMost(i32, -charge_jitter, charge_jitter);
        if (guess.chance(10)) to = guess.towards(start, goal, @intCast(distance));
        // A split of the Impact Dice, often one the board refuses.
        const impact = if (guess.chance(10)) try guess.impactDice() else &.{};
        return .{ .charge_move = .{
            .to = guess.clamped(to),
            .impact = impact,
            .facing = guess.facing(),
        } };
    }

    fn impactDice(guess: *const Guess) ![]const u16 {
        const found = try guess.arena.alloc(u16, guess.random.uintAtMost(u8, 2));
        for (found) |*dice| dice.* = guess.random.uintAtMost(u16, 8);
        return found;
    }

    /// Any Model of one within the reach of Close Combat of any Model of the other; none of a Unit
    /// that is not on the battlefield, as `Reader.unitWithin` has it.
    fn withinReach(a: *const Unit, b: Unit) bool {
        if (!a.onBattlefield() or !b.onBattlefield()) return false;
        for (a.models) |from| for (b.models) |to| {
            const near = engine.geometry.circlesWithin(
                .{ .centre = from.position, .radius = from.base.circle.radius },
                .{ .centre = to.position, .radius = to.base.circle.radius },
                close_combat_reach,
            );
            if (near) return true;
        };
        return false;
    }

    fn closeCombat(guess: *const Guess, unit: *const Unit) !Command {
        var enemies: std.ArrayList(UnitId) = .empty;
        for (guess.view.units) |other| {
            if (other.owner == unit.owner or !other.onBattlefield()) continue;
            if (!withinReach(unit, other)) continue;
            try enemies.append(guess.arena, other.id);
        }
        if (enemies.items.len == 0) return .{ .hold = .{ .unit = unit.id } };
        const close_ranks: ?engine.LeaderPath = if (guess.chance(30)) .{
            .leader = guess.below(@intCast(unit.models.len)),
            .to = guess.towards(
                unit.models[0].position,
                guess.enemyPosition(unit.owner).?,
                close_ranks_length,
            ),
        } else null;
        return .{ .close_combat_attack = .{
            .unit = unit.id,
            .target = guess.pick(UnitId, enemies.items),
            .weapon = guess.below(4),
            .close_ranks = close_ranks,
        } };
    }

    fn ability(guess: *const Guess, unit: UnitId) !Command {
        const usable = try engine.query.usableAbilities(guess.arena, guess.view, unit);
        if (usable.len == 0) return .end_activation;
        const chosen = guess.pick(engine.query.AbilityOption, usable);
        // Only for these, so that other games guess as they did.
        const moves = chosen.ability == .go_go_go or chosen.ability == .leg_enhancements;
        const way: ?engine.LeaderPath = if (moves) try guess.shortMove(unit) else null;
        return .{ .use_ability = .{
            .path = way,
            .unit = unit,
            .owner = chosen.owner,
            .ability = chosen.ability,
            .targets = try guess.targets(),
            .payment = try guess.payment(),
            .discounts = try guess.discounts(),
        } };
    }

    /// Usually none.
    fn discounts(guess: *const Guess) ![]const Discount {
        if (!guess.chance(10)) return &.{};
        const unit: UnitId = guess.random.intRangeAtMost(u8, 1, @intCast(guess.view.units.len));
        const named: Discount = if (guess.chance(50))
            .{ .card = guess.below(5) }
        else
            .{ .consume = .{ .unit = unit, .model = guess.below(6) } };
        return guess.arena.dupe(Discount, &.{named});
    }

    /// Of at most the 2 inches an ability's Move gives.
    fn shortMove(guess: *const Guess, id: UnitId) !engine.LeaderPath {
        const start = guess.view.findUnit(id).?.models[0].position;
        const goal = guess.enemyPosition(guess.view.findUnit(id).?.owner) orelse guess.anywhere();
        return .{
            .to = guess.towards(start, goal, guess.random.intRangeAtMost(i32, 50, 200)),
            .facing = guess.facing(),
        };
    }

    fn reaction(guess: *const Guess, player: engine.PlayerId, trigger: engine.Trigger) !Command {
        if (guess.chance(30)) return .decline_reaction;
        const found = try engine.query.eligibleReactions(guess.arena, guess.view, player, trigger);
        if (found.len == 0) return .decline_reaction;
        const chosen = guess.pick(engine.query.AbilityOption, found);
        const unit = switch (chosen.owner) {
            .unit => |id| id,
            .card => guess.random.uintAtMost(u8, @intCast(guess.view.units.len)),
        };
        return .{ .react = .{
            .unit = unit,
            .ability = chosen.ability,
            .payment = try guess.payment(),
            .discounts = try guess.discounts(),
        } };
    }

    /// The default, or any Models in any order.
    fn removal(guess: *const Guess, asked: engine.Decision.Casualties) !Command {
        if (guess.chance(60)) return .{ .remove_casualties = .{ .models = asked.default } };
        const models = guess.view.findUnit(asked.unit).?.models;
        const order = try guess.arena.alloc(engine.ModelIndex, models.len);
        for (order, 0..) |*model, index| model.* = @intCast(index);
        guess.random.shuffle(engine.ModelIndex, order);
        const count = @min(guess.random.uintAtMost(usize, asked.removable_max), order.len);
        return .{ .remove_casualties = .{ .models = order[0..count] } };
    }

    fn garbageAttack(guess: *const Guess, unit: UnitId) !Command.Attack {
        return .{
            .unit = unit,
            .target = guess.random.uintAtMost(u8, @intCast(guess.view.units.len + 1)),
            .weapon = guess.random.int(u8) % 10,
            .spotter = if (guess.chance(30)) .{
                .unit = unit,
                .model = guess.random.int(u8),
            } else null,
            .close_ranks = if (guess.chance(30)) .{
                .leader = guess.random.int(u8) % 32,
                .to = guess.anywhere(),
            } else null,
            .targets = try guess.unitIds(guess.random.uintAtMost(u8, 10)),
        };
    }

    /// Mostly the own Entry Edge, as most Deploys are; otherwise any way to arrive.
    fn garbageVia(guess: *const Guess, unit: UnitId) @FieldType(Command.UnitPath, "via") {
        const other = guess.random.uintAtMost(u8, @intCast(guess.view.units.len + 1));
        const enabler = guess.garbageOwner(unit);
        return switch (guess.random.uintLessThan(u8, 8)) {
            0 => .{ .table_edge = .{ .enabler = enabler, .edge = .{
                .side = guess.random.enumValue(data.DeploymentCard.Side),
                .from = guess.random.intRangeAtMost(i32, -100, 6000),
                .to = guess.random.intRangeAtMost(i32, -100, 6000),
            } } },
            1 => .{ .place_from = .{ .unit = other, .enabler = enabler } },
            2 => .{ .place_from_entry_edge = .{ .enabler = enabler } },
            3 => .{ .entry_unit = .{ .unit = other, .enabler = enabler } },
            4 => .{ .faction_indicator = .{ .token = guess.random.int(u16) } },
            else => .entry_edge,
        };
    }

    fn garbageOwner(guess: *const Guess, unit: UnitId) engine.AbilityOwner {
        if (guess.random.boolean()) return .{ .unit = unit };
        return .{ .card = guess.random.int(u8) % 10 };
    }

    /// None, or one or two Units, Models, points, Markers, cards or edges.
    fn targets(guess: *const Guess) ![]const engine.Target {
        const found = try guess.arena.alloc(engine.Target, guess.random.uintAtMost(u8, 2));
        for (found) |*target| {
            const unit: UnitId = guess.random.intRangeAtMost(u8, 1, @intCast(guess.view.units.len));
            target.* = switch (guess.random.uintLessThan(u8, 8)) {
                0 => .{ .model = .{ .unit = unit, .model = guess.random.int(u8) % 20 } },
                1 => .{ .point = guess.anywhere() },
                2 => .{ .marker = guess.random.int(u8) % 7 },
                3 => .{ .card = guess.random.uintLessThan(u8, 5) },
                4 => .{ .edge = .{
                    .side = if (guess.random.boolean()) .left else .top,
                    .from = 0,
                    .to = guess.random.intRangeAtMost(i32, 100, 2000),
                } },
                else => .{ .unit = unit },
            };
        }
        return found;
    }

    fn payment(guess: *const Guess) ![]const engine.CardIndex {
        const found = try guess.arena.alloc(engine.CardIndex, guess.random.uintAtMost(u8, 2));
        for (found) |*card| card.* = guess.random.uintLessThan(u8, 4);
        return found;
    }

    fn unitIds(guess: *const Guess, count: u8) ![]const UnitId {
        const found = try guess.arena.alloc(UnitId, count);
        for (found) |*id| id.* = guess.random.uintAtMost(u8, @intCast(guess.view.units.len + 1));
        return found;
    }

    fn modelIndexes(guess: *const Guess) ![]const engine.ModelIndex {
        const found = try guess.arena.alloc(engine.ModelIndex, guess.random.uintAtMost(u8, 6));
        for (found) |*model| model.* = guess.random.int(u8) % 20;
        return found;
    }

    /// Now and then a way to end facing. The data has only round Bases so far, which ignore it;
    /// once it has the Hydralisk and Raven (T8 commit 4) the pool turns real ones.
    fn facing(guess: *const Guess) ?engine.geometry.Facing {
        if (!guess.chance(30)) return null;
        return guess.random.int(engine.geometry.Facing);
    }

    fn facings(guess: *const Guess, count: u8) ![]const engine.geometry.Facing {
        const found = try guess.arena.alloc(engine.geometry.Facing, count);
        for (found) |*turn| turn.* = guess.random.int(engine.geometry.Facing);
        return found;
    }

    fn points(guess: *const Guess, count: u8) ![]const Point {
        const found = try guess.arena.alloc(Point, count);
        for (found) |*point| point.* = guess.anywhere();
        return found;
    }

    /// On the battlefield, or just off it.
    fn anywhere(guess: *const Guess) Point {
        return .{
            .x = guess.random.intRangeAtMost(i32, -200, guess.view.map.width + 200),
            .y = guess.random.intRangeAtMost(i32, -200, guess.view.map.height + 200),
        };
    }

    fn enemyPosition(guess: *const Guess, owner: engine.PlayerId) ?Point {
        var count: u32 = 0;
        var found: ?Point = null;
        for (guess.view.units) |unit| {
            if (unit.owner == owner or !unit.onBattlefield()) continue;
            count += 1;
            if (guess.random.uintLessThan(u32, count) != 0) continue;
            found = unit.models[guess.random.uintLessThan(usize, unit.models.len)].position;
        }
        return found;
    }

    /// About `length` from `start` in the direction of `goal`.
    fn towards(guess: *const Guess, start: Point, goal: Point, length: i32) Point {
        const delta_x = goal.x - start.x;
        const delta_y = goal.y - start.y;
        const span: i32 = @intCast(@max(@max(@abs(delta_x), @abs(delta_y)), 1));
        const reach = @min(length, span);
        return guess.clamped(.{
            .x = start.x + @divTrunc(delta_x * reach, span) +
                guess.random.intRangeAtMost(i32, -aim_jitter, aim_jitter),
            .y = start.y + @divTrunc(delta_y * reach, span) +
                guess.random.intRangeAtMost(i32, -aim_jitter, aim_jitter),
        });
    }

    fn clamped(guess: *const Guess, point: Point) Point {
        return .{
            .x = std.math.clamp(point.x, 0, guess.view.map.width),
            .y = std.math.clamp(point.y, 0, guess.view.map.height),
        };
    }

    fn chance(guess: *const Guess, percent: u8) bool {
        return guess.random.uintLessThan(u8, 100) < percent;
    }

    fn below(guess: *const Guess, count: u8) u8 {
        return guess.random.uintLessThan(u8, @max(count, 1));
    }

    fn pick(guess: *const Guess, comptime T: type, items: []const T) T {
        return items[guess.random.uintLessThan(usize, items.len)];
    }
};

fn squared(from: Point, to: Point) i64 {
    const delta_x: i64 = to.x - from.x;
    const delta_y: i64 = to.y - from.y;
    return delta_x * delta_x + delta_y * delta_y;
}
