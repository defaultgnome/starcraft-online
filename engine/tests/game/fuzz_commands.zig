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

/// Hundredths of an inch: how far a guess strays from where it aims.
const jitter = 150;

pub const Guess = struct {
    /// Reset between guesses; the command's slices live here.
    arena: std.mem.Allocator,
    random: std.Random,
    view: *const GameView,

    /// For the player the top Decision names.
    pub fn command(g: *const Guess) !Command {
        return switch (g.view.decisionTop().?) {
            .activation => |turn| g.activation(turn.player),
            .unit_turn => |turn| g.unitTurn(turn),
            .reaction_window => |window| g.reaction(window.player, window.trigger),
            .choice => |choice| .{ .choose = .{ .option = g.below(choice.option_count) } },
            .draft_pick => |draft| .{ .draft_pick = .{ .option = g.below(draft.option_count) } },
            .charge_move => |move| g.chargeMove(move.unit, move.distance),
            .casualties => |casualties| g.removal(casualties),
        };
    }

    /// A command that need not make any sense, to try the checks at the trust boundary.
    pub fn garbage(g: *const Guess) !Command {
        const unit: UnitId = g.random.uintAtMost(u8, @intCast(g.view.units.len + 1));
        const way: Command.UnitPath = .{
            .unit = unit,
            .to = g.anywhere(),
            .waypoints = try g.points(g.random.uintAtMost(u8, 40)),
            .leader = g.random.int(u8) % 32,
            .from = if (g.random.boolean()) g.anywhere() else null,
            .followers = try g.points(g.random.uintAtMost(u8, 3)),
        };
        return switch (g.random.uintLessThan(u8, 12)) {
            0 => .{ .deploy = way },
            1 => .{ .move = way },
            2 => .{ .disengage = way },
            3 => .{ .run = way },
            4 => .{ .ranged_attack = try g.garbageAttack(unit) },
            5 => .{ .close_combat_attack = try g.garbageAttack(unit) },
            6 => .{ .declare_charge = .{
                .unit = unit,
                .targets = try g.unitIds(g.random.uintAtMost(u8, 10)),
                .leader = g.random.int(u8) % 32,
            } },
            7 => .{ .charge_move = .{ .to = g.anywhere(), .followers = way.followers } },
            8 => .{ .remove_casualties = .{ .models = try g.modelIndexes() } },
            9 => .{ .mission_action = .{
                .unit = unit,
                .marker = g.random.int(u8) % 8,
                .kind = g.random.enumValue(Command.MissionAction.Kind),
            } },
            10 => .{ .use_ability = .{
                .unit = unit,
                .owner = g.garbageOwner(unit),
                .ability = g.random.enumValue(data.AbilityId),
                .targets = try g.targets(),
                .payment = try g.payment(),
            } },
            else => .{ .react = .{
                .unit = unit,
                .ability = g.random.enumValue(data.AbilityId),
                .targets = try g.targets(),
                .payment = try g.payment(),
            } },
        };
    }

    fn activation(g: *const Guess, player: engine.PlayerId) !Command {
        if (g.chance(5)) return .pass;
        var ready: std.ArrayList(UnitId) = .empty;
        for (g.view.units) |unit| {
            if (unit.owner != player) continue;
            if (engine.legalActions(g.view, unit.id).len == 0) continue;
            try ready.append(g.arena, unit.id);
        }
        if (ready.items.len == 0) return .pass;
        return g.act(g.pick(UnitId, ready.items));
    }

    fn unitTurn(g: *const Guess, turn: engine.Decision.UnitTurn) !Command {
        if (turn.stage != .before_action and g.chance(40)) return .end_activation;
        if (engine.legalActions(g.view, turn.unit).len == 0) {
            if (g.chance(50)) return g.ability(turn.unit);
            return .end_activation;
        }
        return g.act(turn.unit);
    }

    fn act(g: *const Guess, id: UnitId) !Command {
        const legal = engine.legalActions(g.view, id);
        if (g.chance(10)) return g.ability(id);
        var kind = g.pick(engine.ActionKind, legal);
        // Holding gets a game nowhere, so it is picked half as often.
        if (kind == .hold) kind = g.pick(engine.ActionKind, legal);
        const unit = g.view.findUnit(id).?;
        return switch (kind) {
            .deploy => g.deploy(unit),
            .move => .{ .move = try g.path(unit) },
            .run => .{ .run = try g.path(unit) },
            .disengage => .{ .disengage = try g.path(unit) },
            .hold, .close_ranks => .{ .hold = .{ .unit = id } },
            .ranged_attack => g.rangedAttack(id),
            .charge => g.declareCharge(unit),
            .close_combat_attack => g.closeCombat(unit),
            .sabotage => .{ .mission_action = .{
                .unit = id,
                .marker = g.below(5),
                .kind = if (g.random.boolean()) .sabotage_up else .sabotage_down,
            } },
            .gather => .{ .mission_action = .{
                .unit = id,
                .marker = g.below(5),
                .kind = .gather,
            } },
        };
    }

    /// From just outside one of the owner's Entry Edges, inward towards the middle.
    fn deploy(g: *const Guess, unit: *const Unit) !Command {
        const card = &data.deployment_cards[@backingInt(g.view.deployment.?)];
        var edges: std.ArrayList(data.DeploymentCard.EntryEdge) = .empty;
        for (card.entry_edges) |edge| {
            if (edge.colour != g.view.players[unit.owner].colour.?) continue;
            try edges.append(g.arena, edge);
        }
        const edge = g.pick(data.DeploymentCard.EntryEdge, edges.items);
        const stretch = engine.geometry.measure.entryStretch(&g.view.map, edge);
        const profile = &data.units[@backingInt(unit.profile)];
        const radius = engine.geometry.baseRadiusFromMillimetres(profile.base_diameter_mm);
        const depth = g.random.intRangeAtMost(i32, radius + 1, 700);
        const across = stretch.a.y == stretch.b.y;
        var from = stretch.a;
        var to = stretch.a;
        if (across) {
            from.x = g.random.intRangeAtMost(i32, stretch.a.x, stretch.b.x);
            from.y = if (stretch.a.y == 0) -radius else stretch.a.y + radius;
            to = .{ .x = from.x, .y = if (stretch.a.y == 0) depth else stretch.a.y - depth };
        } else {
            from.y = g.random.intRangeAtMost(i32, stretch.a.y, stretch.b.y);
            from.x = if (stretch.a.x == 0) -radius else stretch.a.x + radius;
            to = .{ .x = if (stretch.a.x == 0) depth else stretch.a.x - depth, .y = from.y };
        }
        return .{ .deploy = .{ .unit = unit.id, .from = from, .to = to } };
    }

    /// Mostly towards an enemy or a Mission Marker; sometimes any cell the move can reach.
    fn path(g: *const Guess, unit: *const Unit) !Command.UnitPath {
        const leader = g.below(@intCast(unit.models.len));
        const start = unit.models[leader].position;
        if (g.chance(5)) return .{ .unit = unit.id, .leader = leader, .to = start };
        if (g.chance(15)) {
            const to = try g.reachable(unit.id, leader) orelse start;
            return .{ .unit = unit.id, .leader = leader, .to = to };
        }
        const goal = if (g.chance(60))
            g.enemyPosition(unit.owner) orelse g.anywhere()
        else
            g.view.markers[g.below(5)].position;
        const to = g.towards(start, goal, g.random.intRangeAtMost(i32, 200, 650));
        return .{ .unit = unit.id, .leader = leader, .to = to };
    }

    fn reachable(g: *const Guess, unit: UnitId, leader: u8) !?Point {
        const asked: engine.query.Reach = .{ .unit = unit, .leader = leader };
        const shading = engine.query.moveReach(g.arena, g.view, asked) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        var cells: std.ArrayList(u32) = .empty;
        for (shading.cells, 0..) |cell, index| {
            if (cell == '#') try cells.append(g.arena, @intCast(index));
        }
        if (cells.items.len == 0) return null;
        const cell = g.pick(u32, cells.items);
        const step: i32 = @intCast(shading.step);
        return .{
            .x = shading.first.x + @as(i32, @intCast(cell % shading.columns)) * step,
            .y = shading.first.y + @as(i32, @intCast(cell / shading.columns)) * step,
        };
    }

    fn rangedAttack(g: *const Guess, unit: UnitId) !Command {
        var found: std.ArrayList(Command.Attack) = .empty;
        var weapon: u8 = 0;
        while (weapon < 8) : (weapon += 1) {
            const options = engine.query.validTargets(g.arena, g.view, unit, weapon) catch |err|
                switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => break,
                };
            for (options) |option| {
                const attack: Command.Attack = .{
                    .unit = unit,
                    .weapon = weapon,
                    .target = option.unit,
                };
                try found.append(g.arena, attack);
            }
        }
        if (found.items.len == 0) return .{ .run = try g.path(g.view.findUnit(unit).?) };
        return .{ .ranged_attack = g.pick(Command.Attack, found.items) };
    }

    fn declareCharge(g: *const Guess, unit: *const Unit) !Command {
        const found = engine.query.chargeTargets(g.arena, g.view, unit.id) catch |err|
            switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .{ .hold = .{ .unit = unit.id } },
            };
        if (found.len == 0) return .{ .run = try g.path(unit) };
        const named = try g.arena.dupe(UnitId, found);
        g.random.shuffle(UnitId, named);
        const count: usize = if (named.len > 1 and g.chance(20)) 2 else 1;
        return .{ .declare_charge = .{
            .unit = unit.id,
            .targets = named[0..count],
            .leader = g.below(@intCast(unit.models.len)),
        } };
    }

    /// Beside an enemy Model, near enough to Engage it.
    fn chargeMove(g: *const Guess, id: UnitId, distance: u32) !Command {
        if (g.chance(5)) return .timeout;
        const unit = g.view.findUnit(id).?;
        const start = unit.models[0].position;
        // The nearest enemy Model is most likely the one declared.
        var goal = g.enemyPosition(unit.owner) orelse return .timeout;
        for (g.view.units) |other| {
            if (other.owner == unit.owner or !other.onBattlefield()) continue;
            for (other.models) |model| {
                if (squared(start, model.position) < squared(start, goal)) goal = model.position;
            }
        }
        var to = goal;
        to.x += g.random.intRangeAtMost(i32, -220, 220);
        to.y += g.random.intRangeAtMost(i32, -220, 220);
        if (g.chance(10)) to = g.towards(start, goal, @intCast(distance));
        return .{ .charge_move = .{ .to = g.clamped(to) } };
    }

    fn closeCombat(g: *const Guess, unit: *const Unit) !Command {
        var enemies: std.ArrayList(UnitId) = .empty;
        const reader: engine.Reader = .{ .view = g.view, .arena = g.arena };
        for (g.view.units) |other| {
            if (other.owner == unit.owner or !other.onBattlefield()) continue;
            if (reader.unitWithin(unit.id, other.id, 400)) try enemies.append(g.arena, other.id);
        }
        if (enemies.items.len == 0) return .{ .hold = .{ .unit = unit.id } };
        const close_ranks: ?engine.LeaderPath = if (g.chance(30)) .{
            .leader = g.below(@intCast(unit.models.len)),
            .to = g.towards(unit.models[0].position, g.enemyPosition(unit.owner).?, 150),
        } else null;
        return .{ .close_combat_attack = .{
            .unit = unit.id,
            .target = g.pick(UnitId, enemies.items),
            .weapon = g.below(4),
            .close_ranks = close_ranks,
        } };
    }

    fn ability(g: *const Guess, unit: UnitId) !Command {
        const usable = engine.query.usableAbilities(g.arena, g.view, unit) catch |err|
            switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .end_activation,
            };
        if (usable.len == 0) return .end_activation;
        const chosen = g.pick(engine.query.AbilityOption, usable);
        return .{ .use_ability = .{
            .unit = unit,
            .owner = chosen.owner,
            .ability = chosen.ability,
            .targets = try g.targets(),
            .payment = try g.payment(),
        } };
    }

    fn reaction(g: *const Guess, player: engine.PlayerId, trigger: engine.Trigger) !Command {
        if (g.chance(30)) return .decline_reaction;
        const found = engine.query.eligibleReactions(g.arena, g.view, player, trigger) catch |err|
            switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .decline_reaction,
            };
        if (found.len == 0) return .decline_reaction;
        const chosen = g.pick(engine.query.AbilityOption, found);
        const unit = switch (chosen.owner) {
            .unit => |id| id,
            .card => g.random.uintAtMost(u8, @intCast(g.view.units.len)),
        };
        return .{ .react = .{
            .unit = unit,
            .ability = chosen.ability,
            .payment = try g.payment(),
        } };
    }

    /// The default, or any Models in any order.
    fn removal(g: *const Guess, asked: engine.Decision.Casualties) !Command {
        if (g.chance(60)) return .{ .remove_casualties = .{ .models = asked.default } };
        const models = g.view.findUnit(asked.unit).?.models;
        const order = try g.arena.alloc(engine.ModelIndex, models.len);
        for (order, 0..) |*model, index| model.* = @intCast(index);
        g.random.shuffle(engine.ModelIndex, order);
        const count = @min(g.random.uintAtMost(usize, asked.removable_max), order.len);
        return .{ .remove_casualties = .{ .models = order[0..count] } };
    }

    fn garbageAttack(g: *const Guess, unit: UnitId) !Command.Attack {
        return .{
            .unit = unit,
            .target = g.random.uintAtMost(u8, @intCast(g.view.units.len + 1)),
            .weapon = g.random.int(u8) % 10,
            .spotter = if (g.chance(30)) .{ .unit = unit, .model = g.random.int(u8) } else null,
            .close_ranks = if (g.chance(30)) .{
                .leader = g.random.int(u8) % 32,
                .to = g.anywhere(),
            } else null,
            .targets = try g.unitIds(g.random.uintAtMost(u8, 10)),
        };
    }

    fn garbageOwner(g: *const Guess, unit: UnitId) engine.AbilityOwner {
        if (g.random.boolean()) return .{ .unit = unit };
        return .{ .card = g.random.int(u8) % 10 };
    }

    /// None, or one or two Units, Models, points or Markers.
    fn targets(g: *const Guess) ![]const engine.Target {
        const found = try g.arena.alloc(engine.Target, g.random.uintAtMost(u8, 2));
        for (found) |*target| {
            const unit: UnitId = g.random.intRangeAtMost(u8, 1, @intCast(g.view.units.len));
            target.* = switch (g.random.uintLessThan(u8, 8)) {
                0 => .{ .model = .{ .unit = unit, .model = g.random.int(u8) % 20 } },
                1 => .{ .point = g.anywhere() },
                2 => .{ .marker = g.random.int(u8) % 7 },
                else => .{ .unit = unit },
            };
        }
        return found;
    }

    fn payment(g: *const Guess) ![]const engine.CardIndex {
        const found = try g.arena.alloc(engine.CardIndex, g.random.uintAtMost(u8, 2));
        for (found) |*card| card.* = g.random.uintLessThan(u8, 4);
        return found;
    }

    fn unitIds(g: *const Guess, count: u8) ![]const UnitId {
        const found = try g.arena.alloc(UnitId, count);
        for (found) |*id| id.* = g.random.uintAtMost(u8, @intCast(g.view.units.len + 1));
        return found;
    }

    fn modelIndexes(g: *const Guess) ![]const engine.ModelIndex {
        const found = try g.arena.alloc(engine.ModelIndex, g.random.uintAtMost(u8, 6));
        for (found) |*model| model.* = g.random.int(u8) % 20;
        return found;
    }

    fn points(g: *const Guess, count: u8) ![]const Point {
        const found = try g.arena.alloc(Point, count);
        for (found) |*point| point.* = g.anywhere();
        return found;
    }

    /// On the battlefield, or just off it.
    fn anywhere(g: *const Guess) Point {
        return .{
            .x = g.random.intRangeAtMost(i32, -200, g.view.map.width + 200),
            .y = g.random.intRangeAtMost(i32, -200, g.view.map.height + 200),
        };
    }

    fn enemyPosition(g: *const Guess, owner: engine.PlayerId) ?Point {
        var count: u32 = 0;
        var found: ?Point = null;
        for (g.view.units) |unit| {
            if (unit.owner == owner or !unit.onBattlefield()) continue;
            count += 1;
            if (g.random.uintLessThan(u32, count) != 0) continue;
            found = unit.models[g.random.uintLessThan(usize, unit.models.len)].position;
        }
        return found;
    }

    /// About `length` from `start` in the direction of `goal`.
    fn towards(g: *const Guess, start: Point, goal: Point, length: i32) Point {
        const dx = goal.x - start.x;
        const dy = goal.y - start.y;
        const span: i32 = @intCast(@max(@max(@abs(dx), @abs(dy)), 1));
        const reach = @min(length, span);
        return g.clamped(.{
            .x = start.x + @divTrunc(dx * reach, span) +
                g.random.intRangeAtMost(i32, -jitter, jitter),
            .y = start.y + @divTrunc(dy * reach, span) +
                g.random.intRangeAtMost(i32, -jitter, jitter),
        });
    }

    fn clamped(g: *const Guess, point: Point) Point {
        return .{
            .x = std.math.clamp(point.x, 0, g.view.map.width),
            .y = std.math.clamp(point.y, 0, g.view.map.height),
        };
    }

    fn chance(g: *const Guess, percent: u8) bool {
        return g.random.uintLessThan(u8, 100) < percent;
    }

    fn below(g: *const Guess, count: u8) u8 {
        return g.random.uintLessThan(u8, @max(count, 1));
    }

    fn pick(g: *const Guess, comptime T: type, items: []const T) T {
        return items[g.random.uintLessThan(usize, items.len)];
    }
};

fn squared(a: Point, b: Point) i64 {
    const dx: i64 = a.x - b.x;
    const dy: i64 = a.y - b.y;
    return dx * dx + dy * dy;
}
