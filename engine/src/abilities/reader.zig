//! How ability code looks at a game. It wraps only a view, so the same checks run in the browser.
//! Every id passed in must name a Unit of the view, and the view must load as a board: whoever
//! takes a command or a query checks both first.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const owners = @import("owner.zig");
const rules_version = @import("../rules_version.zig");
const loadout_file = @import("../rules/loadout.zig");
const supply = @import("../rules/supply.zig");
const unit_file = @import("../unit.zig");
const Event = @import("../event.zig").Event;
const GameView = @import("../game_view.zig").GameView;
const Scratch = @import("../query/Scratch.zig");
const Rejection = @import("../rejection.zig").Rejection;
const Unit = unit_file.Unit;
const limits = geometry.limits;

/// Part 11, HIDDEN: seen only from this close, in 1/100 inch.
const hidden_sight_distance = 400;
/// Part 11, ON CREEP: how near a Creep Tumor or a Source of Creep, in 1/100 inch.
const creep_distance = 600;

pub const Reader = struct {
    view: *const GameView,
    /// Memory for results the caller may keep. A Reader that builds none leaves it failing.
    arena: std.mem.Allocator = .failing,
    /// Where the Board of the view is built and kept. Null: this Reader never builds one.
    scratch: ?*Scratch = null,
    /// How many answers deep this Reader is: a copy made by `rules/ask.zig` for each answer.
    answer_depth: u8 = 0,
    /// Where this Reader gets ability code: the engine's own unless a State says otherwise.
    lookup: *const abilities.Lookup = &abilities.ability,

    pub const FoundEffect = struct {
        unit: ids.UnitId,
        effect: effect.Effect,
    };

    pub fn before(reader: *const Reader, comptime version: rules_version.RulesVersion) bool {
        return rules_version.before(reader.view.rules_version, version);
    }

    /// The pointer and the slices behind it are the view as it is now: a `Ctx` method that
    /// changes the game replaces them, so ask again after one.
    pub fn unit(reader: *const Reader, id: ids.UnitId) *const Unit {
        return reader.view.findUnit(id).?;
    }

    pub fn profile(reader: *const Reader, id: ids.UnitId) *const data.UnitProfile {
        return content.unitProfile(reader.view.rules_version, reader.unit(id).profile);
    }

    /// What the Unit carries now (rules 9.1.7).
    pub fn loadout(reader: *const Reader, id: ids.UnitId) loadout_file.Loadout {
        return loadout_file.ofUnit(reader.view.rules_version, reader.unit(id));
    }

    pub fn owner(reader: *const Reader, id: ids.UnitId) ids.PlayerId {
        return reader.unit(id).owner;
    }

    pub fn isEnemy(reader: *const Reader, a: ids.UnitId, b: ids.UnitId) bool {
        return reader.owner(a) != reader.owner(b);
    }

    pub fn onBattlefield(reader: *const Reader, id: ids.UnitId) bool {
        return reader.unit(id).onBattlefield();
    }

    pub fn hasStatus(reader: *const Reader, id: ids.UnitId, status: effect.StatusKind) bool {
        const statuses = reader.unit(id).statuses;
        return switch (status) {
            inline else => |kind| @field(statuses, @tagName(kind)),
        };
    }

    pub fn hasTag(reader: *const Reader, id: ids.UnitId, tag: data.CombatTag) bool {
        if (std.mem.findScalar(data.CombatTag, reader.profile(id).combat_tags, tag) != null) {
            return true;
        }
        return tag == .infested and reader.infestedByAshes(id);
    }

    /// ASHES OF THE UED: a Ground Mechanical Terran Unit of a list whose Faction Card prints it
    /// has the Infested Combat Tag, and cannot gain BURROWED (`reserves.cannotBurrow`).
    pub fn infestedByAshes(reader: *const Reader, id: ids.UnitId) bool {
        const printed = reader.profile(id);
        if (printed.faction != .terran) return false;
        const tags = printed.combat_tags;
        if (std.mem.findScalar(data.CombatTag, tags, .ground) == null) return false;
        if (std.mem.findScalar(data.CombatTag, tags, .mechanical) == null) return false;
        return reader.cardPrints(reader.owner(id), .ashes_of_the_ued);
    }

    /// Whether a card `player` holds prints `ability`.
    pub fn cardPrints(reader: *const Reader, player: ids.PlayerId, ability: data.AbilityId) bool {
        const version = reader.view.rules_version;
        for (reader.view.players[player].cards) |held| {
            for (owners.cardAbilities(version, held.card)) |text| {
                if (text.id == ability) return true;
            }
        }
        return false;
    }

    /// A Virus Card ability (Fetid Touch, Growing Infestation): the Unit has INFESTATION and the
    /// other player holds the card that prints `ability`.
    pub fn virusBars(reader: *const Reader, id: ids.UnitId, ability: data.AbilityId) bool {
        if (!reader.hasStatus(id, .infestation)) return false;
        return reader.cardPrints(1 - reader.owner(id), ability);
    }

    /// Growing Infestation, the one rule the offer and the command share: `ability` is a
    /// Reaction of `player`'s, `using` the Unit that uses it and `named` the Units it names or
    /// targets. An infested user bars it, and so does an infested Unit of `player`'s named.
    /// Restoration is spared.
    pub fn growingBars(
        reader: *const Reader,
        player: ids.PlayerId,
        ability: data.AbilityId,
        using: ?ids.UnitId,
        named: []const ids.UnitId,
    ) bool {
        if (ability == .restoration) return false;
        if (using) |id| {
            if (reader.virusBars(id, .growing_infestation)) return true;
        }
        for (named) |id| {
            if (reader.owner(id) == player and reader.virusBars(id, .growing_infestation)) {
                return true;
            }
        }
        return false;
    }

    pub fn isUnique(reader: *const Reader, id: ids.UnitId) bool {
        return reader.profile(id).unique;
    }

    pub fn engaged(reader: *const Reader, id: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (reader.view.units) |other| {
            if (geometry.engagement.unitsEngaged(board, id, other.id)) return true;
        }
        return false;
    }

    /// Any Model of one within `distance` (1/100 inch) of any Model of the other, so a Unit on
    /// the battlefield is within range of itself (FAQ).
    pub fn unitWithin(reader: *const Reader, a: ids.UnitId, b: ids.UnitId, distance: i32) bool {
        if (!reader.onBattlefield(a) or !reader.onBattlefield(b)) return false;
        for (reader.unit(a).models) |from| {
            for (reader.unit(b).models) |to| {
                if (geometry.circlesWithin(circleOf(from), circleOf(to), distance)) return true;
            }
        }
        return false;
    }

    /// Any Model of `from` sees any Model of `to`.
    pub fn unitVisible(reader: *const Reader, from: ids.UnitId, to: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (board.bodies) |body| {
            if (body.unit != from) continue;
            if (reader.sees(board, body, to)) return true;
        }
        return false;
    }

    pub fn modelVisible(reader: *const Reader, from: Event.ModelRef, to: ids.UnitId) bool {
        const board = reader.loadBoard();
        for (board.bodies) |body| {
            if (body.unit != from.unit or body.model != from.model) continue;
            return reader.sees(board, body, to);
        }
        return false;
    }

    pub fn findEffect(
        reader: *const Reader,
        id: ids.UnitId,
        source: data.AbilityId,
    ) ?effect.Effect {
        for (reader.unit(id).effects) |held| {
            if (held.source == source) return held;
        }
        return null;
    }

    /// The effect of `source` that `from_unit` made, on whatever living Unit carries it.
    pub fn findEffectFrom(
        reader: *const Reader,
        from_unit: ids.UnitId,
        source: data.AbilityId,
    ) ?FoundEffect {
        for (reader.view.units) |carrier| {
            // Rules 7.4: a Destroyed Unit's effects have ended.
            if (carrier.destroyed) continue;
            const held = reader.findEffect(carrier.id, source) orelse continue;
            if (held.from_unit == from_unit) return .{ .unit = carrier.id, .effect = held };
        }
        return null;
    }

    pub fn currentSupply(reader: *const Reader, id: ids.UnitId) u8 {
        return supply.currentSupply(reader, id);
    }

    pub fn activatedThisPhase(reader: *const Reader, id: ids.UnitId) bool {
        return reader.unit(id).activated_in == reader.view.phase;
    }

    /// Part 11, ON CREEP: a Ground Zerg Unit within 6" of any Creep Tumor or any Model of a
    /// Source of Creep, whoever's it is.
    pub fn onCreep(reader: *const Reader, id: ids.UnitId) bool {
        if (reader.profile(id).faction != .zerg or !reader.hasTag(id, .ground)) return false;
        for (reader.view.tokens) |token| {
            if (token.kind != .creep_tumor) continue;
            if (reader.tokenWithin(id, token.id, creep_distance)) return true;
        }
        for (reader.view.units) |source| {
            if (!reader.isSourceOfCreep(source.id)) continue;
            if (reader.unitWithin(id, source.id, creep_distance)) return true;
        }
        return false;
    }

    /// The enemy Units on the battlefield nearest any Model of `from`, all that tie, by id
    /// order: a prefix of `found`.
    pub fn closestEnemies(
        reader: *const Reader,
        from: ids.UnitId,
        found: *[limits.board_model_count_max]ids.UnitId,
    ) []const ids.UnitId {
        var count: usize = 0;
        var nearest: u32 = std.math.maxInt(u32);
        for (reader.view.units) |other| {
            if (!other.onBattlefield() or !reader.isEnemy(from, other.id)) continue;
            const distance = reader.distanceBetween(from, other.id) orelse continue;
            if (distance > nearest) continue;
            if (distance < nearest) count = 0;
            nearest = distance;
            found[count] = other.id;
            count += 1;
        }
        return found[0..count];
    }

    /// How many Models of `id` are within `distance` (1/100 inch) of any Model of `other`.
    pub fn modelsWithin(
        reader: *const Reader,
        id: ids.UnitId,
        other: ids.UnitId,
        distance: i32,
    ) u8 {
        if (!reader.onBattlefield(id) or !reader.onBattlefield(other)) return 0;
        var count: u8 = 0;
        for (reader.unit(id).models) |from| {
            for (reader.unit(other).models) |to| {
                if (!geometry.circlesWithin(circleOf(from), circleOf(to), distance)) continue;
                count += 1;
                break;
            }
        }
        return count;
    }

    /// Whether any Model of `id` is within `distance` of the token's edge (rules 7.3.1); false
    /// when there is no such token.
    pub fn tokenWithin(reader: *const Reader, id: ids.UnitId, token: u16, distance: i32) bool {
        if (!reader.onBattlefield(id)) return false;
        const held = reader.view.findToken(token) orelse return false;
        for (reader.unit(id).models) |model| {
            if (geometry.circlesWithin(circleOf(model), held.circle, distance)) return true;
        }
        return false;
    }

    pub const TargetOptions = struct {
        /// False when the ability's text waives it.
        line_of_sight: bool = true,
        /// The text says so ("including Units with the Structure ability"): a Structure or a
        /// Decoy may be named.
        untargetable_allowed: bool = false,
    };

    /// Rules 10.1: why `user`'s ability cannot target `target`, or null. `range` is in 1/100
    /// inch; null is no limit. A card has nowhere to measure or look from (FAQ), so it takes
    /// no range; one that measures from a Unit passes that Unit.
    pub fn targetRefusal(
        reader: *const Reader,
        user: command.AbilityOwner,
        target: ids.UnitId,
        range: ?i32,
        options: TargetOptions,
    ) ?Rejection {
        if (!reader.onBattlefield(target)) return .target_illegal;
        // D15: neither a Structure nor a Decoy is a target of an ability.
        if (!options.untargetable_allowed and reader.untargetable(target)) return .target_illegal;
        const from = switch (user) {
            .unit => |id| id,
            .card => {
                std.debug.assert(range == null);
                return null;
            },
        };
        if (range) |distance| {
            if (!reader.unitWithin(from, target, distance)) return .target_out_of_range;
        }
        // R-056: a pick is a target too, so Line of Sight is from the ability's user.
        // R-126: a HIDDEN friend too is seen only from 4".
        if (options.line_of_sight and !reader.unitVisible(from, target)) {
            return .target_not_visible;
        }
        return null;
    }

    /// Whether a Model of a Unit on the battlefield that is not `player`'s is within `distance`
    /// (1/100 inch) of `circle`.
    pub fn enemyModelWithin(
        reader: *const Reader,
        player: ids.PlayerId,
        circle: geometry.Circle,
        distance: i32,
    ) bool {
        for (reader.view.units) |other| {
            if (other.owner == player or !other.onBattlefield()) continue;
            for (other.models) |model| {
                if (geometry.circlesWithin(circle, circleOf(model), distance)) return true;
            }
        }
        return false;
    }

    /// The view as a Board, built when first asked and kept while the view stays as it is. Like
    /// `unit`, it is the view as it is now: ask again after a change. Running out of memory is
    /// the Scratch's `failure`.
    pub fn loadBoard(reader: *const Reader) *const geometry.Board {
        return reader.scratch.?.board(reader.view);
    }

    /// Part 11, HIDDEN: near any Model of a HIDDEN Unit, the whole Unit may be seen.
    pub fn revealed(
        reader: *const Reader,
        board: *const geometry.Board,
        eye: geometry.Body,
        target: ids.UnitId,
    ) bool {
        return !reader.hasStatus(target, .hidden) or nearAny(board, eye, target);
    }

    pub fn isSourceOfCreep(reader: *const Reader, id: ids.UnitId) bool {
        return reader.printsAbility(id, .source_of_creep) and !reader.setThisRound(id);
    }

    /// A Pylon or Omega Worm in the Round its card set it: its Special Abilities are off, and
    /// Structure (and so Detection and Source of Creep, as the card reads) with them.
    pub fn setThisRound(reader: *const Reader, id: ids.UnitId) bool {
        return reader.findEffect(id, .pylon_warp_in) != null or
            reader.findEffect(id, .omega_network) != null or
            reader.findEffect(id, .hostile_incubation) != null;
    }

    /// Whether `player` has a `card` Unit on the battlefield.
    pub fn hasUnitOf(reader: *const Reader, player: ids.PlayerId, card: data.UnitProfileId) bool {
        for (reader.view.units) |held| {
            if (held.owner == player and held.profile == card and held.onBattlefield()) {
                return true;
            }
        }
        return false;
    }

    /// Whether a Base at `circle` stands at GROUND LEVEL.
    pub fn groundLevel(reader: *const Reader, circle: geometry.Circle) bool {
        const found = geometry.elevation.standing(reader.loadBoard(), circle, false);
        return found.elevation == .ground;
    }

    /// Whether the Unit's card prints the ability.
    pub fn printsAbility(reader: *const Reader, id: ids.UnitId, ability: data.AbilityId) bool {
        for (reader.profile(id).abilities) |printed| {
            if (printed.id == ability) return true;
        }
        return false;
    }

    /// D15, R-176: the Unit prints Structure. A Biological Structure is not one: it activates.
    pub fn isStructure(reader: *const Reader, id: ids.UnitId) bool {
        return reader.printsAbility(id, .structure);
    }

    /// Structure and Decoy: "cannot be the target of an ability, unless stated otherwise". Power
    /// of the Horde: the same, in the Movement Phase.
    pub fn untargetable(reader: *const Reader, id: ids.UnitId) bool {
        if (reader.protectedByHorde(id)) return true;
        return reader.isStructure(id) or reader.printsAbility(id, .decoy);
    }

    /// Power of the Horde (R-188): in the Movement Phase no ability may target the Unit.
    pub fn protectedByHorde(reader: *const Reader, id: ids.UnitId) bool {
        return reader.view.phase == .movement and reader.printsAbility(id, .power_of_the_horde);
    }

    /// The gap between the nearest two Models, rounded down; null with no Models to measure.
    fn distanceBetween(reader: *const Reader, a: ids.UnitId, b: ids.UnitId) ?u32 {
        var nearest: ?u32 = null;
        for (reader.unit(a).models) |from| {
            for (reader.unit(b).models) |to| {
                const gap = geometry.edgeDistanceFloor(circleOf(from), circleOf(to));
                nearest = @min(gap, nearest orelse gap);
            }
        }
        return nearest;
    }

    fn sees(
        reader: *const Reader,
        board: *const geometry.Board,
        eye: geometry.Body,
        target: ids.UnitId,
    ) bool {
        if (!reader.revealed(board, eye, target)) return false;
        for (board.bodies) |body| {
            if (body.unit != target) continue;
            const there = body.viewpoint();
            if (geometry.line_of_sight.visible(board, eye.viewpoint(), there)) return true;
        }
        return false;
    }
};

fn nearAny(board: *const geometry.Board, eye: geometry.Body, target: ids.UnitId) bool {
    for (board.bodies) |body| {
        if (body.unit != target) continue;
        if (geometry.circlesWithin(eye.circle, body.circle, hidden_sight_distance)) return true;
    }
    return false;
}

pub fn circleOf(model: unit_file.Model) geometry.Circle {
    return model.base.at(model.position, model.facing);
}

test {
    _ = @import("reader_test.zig");
}

test "a Reader over the fixture view answers who is whose and what they are" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fixture = @embedFile("game_view_fixture");
    const view = try std.json.parseFromSliceLeaky(GameView, arena.allocator(), fixture, .{});
    const reader: Reader = .{ .view = &view, .arena = arena.allocator() };
    const first = view.units[0];
    const second = view.units[1];
    try std.testing.expectEqual(first.owner, reader.owner(first.id));
    try std.testing.expect(reader.isEnemy(first.id, second.id));
    try std.testing.expect(!reader.isEnemy(first.id, first.id));
    try std.testing.expect(reader.hasTag(first.id, .ground));
    try std.testing.expect(!reader.hasTag(first.id, .flying));
}

test "statuses, effects, Supply and Activation Markers are read from the Unit" {
    const slow: effect.Effect = .{
        .source = .concussive_shells,
        .from_unit = 7,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 2 } },
    };
    const model: unit_file.Model = .{
        .position = .{ .x = 100, .y = 100 },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    };
    const models: [6]unit_file.Model = @splat(model);
    var units = [_]Unit{.{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = true,
        .models = &models,
        .statuses = .{ .burrowed = true },
        .effects = &.{slow},
        .activated_in = .movement,
    }};
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    const reader: Reader = .{ .view = &view, .arena = std.testing.allocator };
    try std.testing.expect(reader.hasStatus(1, .burrowed));
    try std.testing.expect(!reader.hasStatus(1, .hidden));
    try std.testing.expect(!reader.isUnique(1));
    try std.testing.expect(reader.findEffect(1, .concussive_shells) != null);
    try std.testing.expect(reader.findEffect(1, .stimpack) == null);
    try std.testing.expectEqual(1, reader.findEffectFrom(7, .concussive_shells).?.unit);
    try std.testing.expect(reader.findEffectFrom(8, .concussive_shells) == null);
    // Marines 9/6/3 Models: Supply 2/1/0.
    try std.testing.expectEqual(1, reader.currentSupply(1));
    try std.testing.expect(reader.activatedThisPhase(1));
    units[0].destroyed = true;
    try std.testing.expect(reader.findEffectFrom(7, .concussive_shells) == null);
}
