//! Army List legality (rules 9.1): the server and the web list builder ask the same question.
//! Every broken rule is reported, so the builder can show them all.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const content = @import("content.zig");
const RulesVersion = @import("rules_version.zig").RulesVersion;

const Upgrade = std.meta.Elem(@FieldType(data.UnitProfile, "upgrades"));

/// Soft limit: Units in a list (2000 Minerals buys about 20).
pub const list_units_max = 40;
/// Soft limit: Tactical Cards in a list.
const list_tactical_cards_max = 24;
/// Soft limit: upgrades on one Unit (most Unit Cards list 3 to 6).
const unit_upgrades_max = 16;

/// Hard limit (rules 9.2): Mission Cards, and Deployment Cards, a player brings to the Draft.
pub const draft_cards_per_kind = 2;

/// Hard limit: violations one report can hold. Per list: the Faction Card, the three sizes and
/// `no_units`, three Creep Card rules, two Virus Card rules, two Draft card counts, each Army Slot,
/// Minerals and Vespene Gas. Per card: three rules. Per Draft card: two rules, for each of two
/// kinds. Per unit: six rules, and three for each of its upgrades.
const violations_count_max = 1 + 3 + 3 + 2 + 2 + std.enums.values(data.ArmySlot).len + 2 +
    draft_cards_per_kind * 2 * 2 + list_tactical_cards_max * 3 +
    list_units_max * (6 + unit_upgrades_max * 3);

/// A player's Army List as the builder edits it and the server stores it. The server's row holds
/// the name, owner and limits the list was built for. R-011: it holds the 2 Mission and 2
/// Deployment Cards for the Draft.
pub const List = struct {
    /// Null while the builder has not picked one: such a list is never legal.
    faction_card: ?data.FactionCardId,
    /// Repeats allowed unless the card is Unique.
    tactical_cards: []const data.TacticalCardId = &.{},
    /// Required for a Faction Card with the Zerg Creep ability; otherwise null.
    creep_card: ?data.CreepCardId = null,
    /// Required for a Faction Card with the Infestation ability; otherwise null.
    virus_card: ?data.VirusCardId = null,
    units: []const ListUnit = &.{},
    /// Rules 9.2, R-011: 2 different Mission Cards for the Draft. Empty in lists stored before.
    mission_cards: []const data.MissionCardId = &.{},
    deployment_cards: []const data.DeploymentCardId = &.{},
};

pub const ListUnit = struct {
    profile: data.UnitProfileId,
    /// Model count of the chosen Composition Option (not its index: stable across versions).
    models: u8,
    /// Each a different entry on this Unit's card. Order is kept.
    upgrades: []const data.UpgradeId = &.{},
};

/// What a list is checked against: an Engagement Scale, or Custom limits (not a scale).
pub const TableSettings = union(enum) {
    scale: data.EngagementScale,
    custom: Custom,

    /// R-010: each limit is set on its own.
    pub const Custom = struct { minerals_max: u16, gas_max: u16 };
};

/// What the list spends is `Totals`, from `totals`.
pub const ListReport = struct {
    /// Empty means legal. Ordered by `ListRule`, then by position in the list.
    violations: []const ListViolation,
    /// Army Slots filled by units, and opened by the Faction Card plus Tactical Cards.
    slots_used: ArmySlotCounts,
    slots_open: ArmySlotCounts,
    /// R-012: the Faction Card takes a Creep Card. False without a Faction Card.
    creep_card_wanted: bool,
    /// INFESTATION: the Faction Card takes a Virus Card. False without a Faction Card.
    virus_card_wanted: bool,
};

/// Mineral cost (option plus upgrades) and Supply Value, which is also the Army Slots the unit
/// takes (rules 9.1.6); both 0 when the unit's composition is invalid, and for units past the
/// soft limit.
pub const ListUnitLine = struct { minerals: u32, supply: u8 };

/// What the builder has picked so far. No Faction Card is needed to price it.
pub const Selection = struct {
    tactical_cards: []const data.TacticalCardId = &.{},
    creep_card: ?data.CreepCardId = null,
    virus_card: ?data.VirusCardId = null,
    units: []const ListUnit = &.{},
};

/// What a Selection costs against a table's limits.
pub const Totals = struct {
    minerals_spent: u32,
    minerals_max: u32,
    gas_spent: u32,
    gas_max: u32,
    /// Supply Value of all the units (R-007: upgrades that change Supply do not count here).
    supply: u32,
    /// One per `Selection.units`, same order.
    units: []const ListUnitLine,
};

/// The Mineral and Vespene Gas a table allows (R-010).
pub const TableLimits = struct { minerals_max: u32, gas_max: u32 };

/// `data.ArmySlots` holds u8; sums over many repeated cards pass 255.
pub const ArmySlotCounts = struct {
    core: u16 = 0,
    elite: u16 = 0,
    support: u16 = 0,
    hero: u16 = 0,
    rockstar: u16 = 0,
};

pub const ListViolation = struct {
    rule: ListRule,
    /// What the UI highlights.
    at: ListLocation = .list,
    /// "value / limit" for rules that count something; both 0 otherwise.
    value: u32 = 0,
    limit: u32 = 0,
};

pub const ListLocation = union(enum) {
    list,
    faction_card,
    creep_card,
    virus_card,
    /// Index into `List.tactical_cards`.
    tactical_card: u16,
    /// Index into `List.units`.
    unit: u16,
    /// Index into `List.mission_cards`.
    mission_card: u16,
    /// Index into `List.deployment_cards`.
    deployment_card: u16,
    upgrade: UpgradeAt,
    slot: data.ArmySlot,

    /// Indexes into the list.
    pub const UpgradeAt = struct { unit: u16, upgrade: u16 };
};

/// Declared in check order, which is the order of violations in a report.
pub const ListRule = enum {
    faction_card_missing,
    too_many_units,
    too_many_tactical_cards,
    no_units,
    tactical_card_wrong_faction,
    tactical_card_needs_faction_card,
    tactical_card_unique_repeated,
    creep_card_missing,
    creep_card_not_allowed,
    creep_card_needs_faction_card,
    virus_card_missing,
    virus_card_not_allowed,
    mission_cards_count,
    deployment_cards_count,
    mission_card_repeated,
    deployment_card_repeated,
    mission_card_wrong_scale,
    deployment_card_wrong_scale,
    unit_wrong_faction,
    unit_needs_faction_card,
    unit_unique_repeated,
    unit_exclusive,
    summoned_unit,
    composition_invalid,
    too_many_upgrades,
    upgrade_not_on_card,
    upgrade_repeated,
    specialists_exceed_models,
    upgrades_replace_same_weapon,
    slots_exceeded,
    minerals_exceeded,
    gas_exceeded,

    /// Rules about the Mission and Deployment Cards the list brings to the Draft.
    pub fn isDraftCard(rule: ListRule) bool {
        return switch (rule) {
            .mission_cards_count,
            .deployment_cards_count,
            .mission_card_repeated,
            .deployment_card_repeated,
            .mission_card_wrong_scale,
            .deployment_card_wrong_scale,
            => true,
            else => false,
        };
    }

    pub fn message(rule: ListRule) []const u8 {
        return switch (rule) {
            .faction_card_missing => "Choose a Faction Card.",
            .too_many_units => "The list has more Units than the limit.",
            .too_many_tactical_cards => "The list has more Tactical Cards than the limit.",
            .no_units => "The list needs at least one Unit.",
            .tactical_card_wrong_faction => "This Tactical Card belongs to another Faction.",
            .tactical_card_needs_faction_card => "This Tactical Card needs a different " ++
                "Faction Card.",
            .tactical_card_unique_repeated => "Only one copy of this Unique Tactical " ++
                "Card is allowed.",
            .creep_card_missing => "This Faction Card needs a Creep Card.",
            .creep_card_not_allowed => "This Faction Card cannot take a Creep Card.",
            .creep_card_needs_faction_card => "This Creep Card needs a different Faction Card.",
            .virus_card_missing => "This Faction Card needs a Virus Card.",
            .virus_card_not_allowed => "This Faction Card cannot take a Virus Card.",
            .mission_cards_count => "An Army List needs 2 Mission Cards.",
            .deployment_cards_count => "An Army List needs 2 Deployment Cards.",
            .mission_card_repeated => "This Mission Card is already in the list.",
            .deployment_card_repeated => "This Deployment Card is already in the list.",
            .mission_card_wrong_scale => "This Mission Card is for another Engagement Scale.",
            .deployment_card_wrong_scale => "This Deployment Card is for another " ++
                "Engagement Scale.",
            .unit_wrong_faction => "This Unit belongs to another Faction.",
            .unit_needs_faction_card => "This Unit needs a different Faction Card.",
            .unit_unique_repeated => "Only one of this Unique Unit is allowed.",
            .unit_exclusive => "This Unit cannot be in the same army as another Unit in the list.",
            .summoned_unit => "This Unit is brought in by an ability and cannot be in an " ++
                "Army List.",
            .composition_invalid => "This Unit cannot be fielded with that many models.",
            .too_many_upgrades => "This Unit has more upgrades than the limit.",
            .upgrade_not_on_card => "This upgrade is not on the Unit Card.",
            .upgrade_repeated => "This Unit already has this upgrade.",
            .specialists_exceed_models => "Each Specialist upgrade needs its own model.",
            .upgrades_replace_same_weapon => "Another upgrade already replaces this weapon.",
            .slots_exceeded => "Units fill more Army Slots than the cards open.",
            .minerals_exceeded => "Units and upgrades cost more Minerals than the limit.",
            .gas_exceeded => "Cards cost more Vespene Gas than the limit.",
        };
    }
};

/// R-002: the data's costs are the rules version's costs. R-015: every Wave is allowed.
/// The report lives in `arena`. R-016: nothing is kept between calls, so a list edited at a
/// table is simply validated again.
pub fn validate(
    arena: Allocator,
    list: List,
    rules_version: RulesVersion,
    table_settings: TableSettings,
) Allocator.Error!ListReport {
    return validateContent(arena, content.tables(rules_version).*, list, table_settings);
}

/// `tables` is the rules version's content; tests pass small ones.
/// Rules 9.1. Not checked because the types allow nothing else: at most one Faction Card (5.4),
/// at most one Creep Card, and no Grand Offensive. Without a Faction Card the rules that compare
/// against it are not checked. Summoned Units (9.1.9) have no card in the data.
fn validateContent(
    arena: Allocator,
    tables: content.Tables,
    list: List,
    table_settings: TableSettings,
) Allocator.Error!ListReport {
    var check: Check = .{
        .tables = tables,
        .faction_card = if (list.faction_card) |id| find(tables.faction_cards, id) else null,
        .creep_card = list.creep_card,
        .virus_card = list.virus_card,
        .tactical_cards = list.tactical_cards[0..@min(
            list.tactical_cards.len,
            list_tactical_cards_max,
        )],
        .units = list.units[0..@min(list.units.len, list_units_max)],
        .table_settings = table_settings,
        .violations = try .initCapacity(arena, violations_count_max),
    };
    const total = try totalsContent(arena, tables, .{
        .tactical_cards = list.tactical_cards,
        .creep_card = list.creep_card,
        .virus_card = list.virus_card,
        .units = list.units,
    }, table_settings);
    const lines = total.units;

    if (check.faction_card == null) check.report(.faction_card_missing, .faction_card);
    check.size(list);
    check.tacticalCards();
    const creep_card_wanted = check.creepCard();
    const virus_card_wanted = check.virusCard();
    check.draftCards(list);
    var slots_used: ArmySlotCounts = .{};
    for (check.units, lines[0..check.units.len], 0..) |unit, line, index| {
        const profile = find(tables.units, unit.profile);
        check.unit(profile, @intCast(index));
        check.upgrades(profile, @intCast(index));
        if (profile.slot) |slot| addSlots(&slots_used, slot, line.supply);
    }
    const slots_open = slotsOpen(tables, check.faction_card, check.tactical_cards);
    // The Faction Card opens most slots: without one, a slot count would only mislead.
    if (check.faction_card != null) check.slots(slots_used, slots_open);
    check.limit(.minerals_exceeded, .list, total.minerals_spent, total.minerals_max);
    check.limit(.gas_exceeded, .list, total.gas_spent, total.gas_max);

    assert(lines.len == list.units.len);
    // Stable, so violations of one rule stay in list order.
    std.sort.block(ListViolation, check.violations.items, {}, ruleBefore);
    return .{
        .violations = check.violations.items,
        .slots_used = slots_used,
        .slots_open = slots_open,
        .creep_card_wanted = creep_card_wanted,
        .virus_card_wanted = virus_card_wanted,
    };
}

/// What a Selection costs: one arithmetic for the browser's totals and the legality check.
/// Units and Tactical Cards past the soft limits count for nothing.
pub fn totals(
    arena: Allocator,
    rules_version: RulesVersion,
    selection: Selection,
    table_settings: TableSettings,
) Allocator.Error!Totals {
    return totalsContent(arena, content.tables(rules_version).*, selection, table_settings);
}

fn totalsContent(
    arena: Allocator,
    tables: content.Tables,
    selection: Selection,
    table_settings: TableSettings,
) Allocator.Error!Totals {
    const lines = try arena.alloc(ListUnitLine, selection.units.len);
    @memset(lines, .{ .minerals = 0, .supply = 0 });
    const units = selection.units[0..@min(selection.units.len, list_units_max)];
    var minerals_spent: u32 = 0;
    var supply: u32 = 0;
    for (units, lines[0..units.len]) |unit, *line| {
        line.* = unitLine(find(tables.units, unit.profile), unit);
        minerals_spent += line.minerals;
        supply += line.supply;
    }
    const cards = selection.tactical_cards[0..@min(
        selection.tactical_cards.len,
        list_tactical_cards_max,
    )];
    const limits = limitsOf(table_settings);
    return .{
        .minerals_spent = minerals_spent,
        .minerals_max = limits.minerals_max,
        .gas_spent = gasSpent(tables, cards, selection),
        .gas_max = limits.gas_max,
        .supply = supply,
        .units = lines,
    };
}

fn ruleBefore(_: void, a: ListViolation, b: ListViolation) bool {
    return @backingInt(a.rule) < @backingInt(b.rule);
}

/// The list being checked, cut to the soft limits, and what is wrong with it so far.
const Check = struct {
    tables: content.Tables,
    faction_card: ?*const data.FactionCard,
    creep_card: ?data.CreepCardId,
    virus_card: ?data.VirusCardId,
    tactical_cards: []const data.TacticalCardId,
    units: []const ListUnit,
    table_settings: TableSettings,
    /// R-011: at a Custom table, the scale of the list's first card; the rest must agree.
    draft_scale: ?data.EngagementScale = null,
    violations: std.ArrayList(ListViolation),

    fn add(check: *Check, violation: ListViolation) void {
        check.violations.appendAssumeCapacity(violation);
    }

    fn report(check: *Check, rule: ListRule, at: ListLocation) void {
        check.add(.{ .rule = rule, .at = at });
    }

    /// Reports `rule` when `value` is over `value_max`.
    fn limit(
        check: *Check,
        rule: ListRule,
        at: ListLocation,
        value: usize,
        value_max: u32,
    ) void {
        if (value <= value_max) return;
        check.add(.{ .rule = rule, .at = at, .value = @intCast(value), .limit = value_max });
    }

    fn size(check: *Check, list: List) void {
        check.limit(.too_many_units, .list, list.units.len, list_units_max);
        const cards_count = list.tactical_cards.len;
        check.limit(.too_many_tactical_cards, .list, cards_count, list_tactical_cards_max);
        // R-009
        if (list.units.len == 0) check.report(.no_units, .list);
    }

    fn tacticalCards(check: *Check) void {
        for (check.tactical_cards, 0..) |id, index| {
            const card = find(check.tables.tactical_cards, id);
            const at: ListLocation = .{ .tactical_card = @intCast(index) };
            if (check.faction_card) |faction_card| {
                if (card.faction != faction_card.faction) {
                    check.report(.tactical_card_wrong_faction, at);
                }
                if (!allows(faction_card, card.faction_card_required)) {
                    check.report(.tactical_card_needs_faction_card, at);
                }
            }
            // R-013
            const earlier = check.tactical_cards[0..index];
            if (card.unique and std.mem.indexOfScalar(data.TacticalCardId, earlier, id) != null) {
                check.report(.tactical_card_unique_repeated, at);
            }
        }
    }

    fn draftCards(check: *Check, list: List) void {
        check.countIsTwo(.mission_cards_count, list.mission_cards.len);
        check.countIsTwo(.deployment_cards_count, list.deployment_cards.len);
        const missions = list.mission_cards[0..@min(list.mission_cards.len, draft_cards_per_kind)];
        const deployments = list.deployment_cards[0..@min(
            list.deployment_cards.len,
            draft_cards_per_kind,
        )];
        if (missions.len > 0) {
            check.draft_scale = find(check.tables.mission_cards, missions[0]).engagement_scale;
        } else if (deployments.len > 0) {
            const first = find(check.tables.deployment_cards, deployments[0]);
            check.draft_scale = first.engagement_scale;
        }
        for (missions, 0..) |id, index| {
            const at: ListLocation = .{ .mission_card = @intCast(index) };
            if (std.mem.indexOfScalar(data.MissionCardId, missions[0..index], id) != null) {
                check.report(.mission_card_repeated, at);
            }
            const card = find(check.tables.mission_cards, id);
            if (check.otherScale(card.engagement_scale)) {
                check.report(.mission_card_wrong_scale, at);
            }
        }
        for (deployments, 0..) |id, index| {
            const at: ListLocation = .{ .deployment_card = @intCast(index) };
            const earlier = deployments[0..index];
            if (std.mem.indexOfScalar(data.DeploymentCardId, earlier, id) != null) {
                check.report(.deployment_card_repeated, at);
            }
            const card = find(check.tables.deployment_cards, id);
            if (check.otherScale(card.engagement_scale)) {
                check.report(.deployment_card_wrong_scale, at);
            }
        }
    }

    /// Reports a count other than `draft_cards_per_kind`.
    fn countIsTwo(check: *Check, rule: ListRule, count: usize) void {
        if (count == draft_cards_per_kind) return;
        check.add(.{ .rule = rule, .value = @intCast(count), .limit = draft_cards_per_kind });
    }

    fn otherScale(check: *const Check, scale: data.EngagementScale) bool {
        return switch (check.table_settings) {
            .scale => |wanted| wanted != scale,
            // R-011: the map sets the table's scale, so a Custom list's cards must agree.
            .custom => blk: {
                assert(check.draft_scale != null);
                break :blk scale != check.draft_scale.?;
            },
        };
    }

    /// Returns whether the Faction Card takes a Creep Card.
    fn creepCard(check: *Check) bool {
        const faction_card = check.faction_card orelse return false;
        // R-012: the card's ability asks for a Creep Card, not its Faction.
        const wanted = for (faction_card.abilities) |ability| {
            if (ability.id == .zerg_creep) break true;
        } else false;
        const id = check.creep_card orelse {
            if (wanted) check.report(.creep_card_missing, .creep_card);
            return wanted;
        };
        if (!wanted) check.report(.creep_card_not_allowed, .creep_card);
        const card = find(check.tables.creep_cards, id);
        if (!allows(faction_card, card.faction_card_required)) {
            check.report(.creep_card_needs_faction_card, .creep_card);
        }
        return wanted;
    }

    /// Returns whether the Faction Card takes a Virus Card. INFESTATION asks for one, as Zerg
    /// Creep asks for a Creep Card.
    fn virusCard(check: *Check) bool {
        const faction_card = check.faction_card orelse return false;
        const wanted = for (faction_card.abilities) |ability| {
            if (ability.id == .infestation) break true;
        } else false;
        if (wanted and check.virus_card == null) check.report(.virus_card_missing, .virus_card);
        if (!wanted and check.virus_card != null) {
            check.report(.virus_card_not_allowed, .virus_card);
        }
        return wanted;
    }

    /// R-014: a unit failing these still counts toward Army Slots and Minerals.
    fn unit(check: *Check, profile: *const data.UnitProfile, index: u16) void {
        const at: ListLocation = .{ .unit = index };
        if (check.faction_card) |faction_card| {
            const guest = infestedTerran(faction_card, profile);
            if (profile.faction != faction_card.faction and !guest) {
                check.report(.unit_wrong_faction, at);
            }
            if (!allows(faction_card, profile.faction_card_required)) {
                check.report(.unit_needs_faction_card, at);
            }
        }
        var repeated = false;
        var excluded = false;
        for (check.units[0..index]) |earlier| {
            if (earlier.profile == profile.id) repeated = true;
            // R-004: either card may name the other.
            const other = find(check.tables.units, earlier.profile);
            if (profile.exclusive_with == other.id) excluded = true;
            if (other.exclusive_with == profile.id) excluded = true;
        }
        // R-003
        if (profile.unique and repeated) check.report(.unit_unique_repeated, at);
        if (excluded) check.report(.unit_exclusive, at);
        if (profile.summoned) check.report(.summoned_unit, at);
        const models = check.units[index].models;
        if (compositionIndex(profile, models) == null) {
            check.add(.{ .rule = .composition_invalid, .at = at, .value = models });
        }
    }

    fn upgrades(check: *Check, profile: *const data.UnitProfile, unit_index: u16) void {
        const listed = check.units[unit_index];
        const at_unit: ListLocation = .{ .unit = unit_index };
        check.limit(.too_many_upgrades, at_unit, listed.upgrades.len, unit_upgrades_max);
        const checked = listed.upgrades[0..@min(listed.upgrades.len, unit_upgrades_max)];
        var specialists_count: u32 = 0;
        var specialist_over: ?ListLocation = null;
        for (checked, 0..) |id, index| {
            const at: ListLocation = .{
                .upgrade = .{ .unit = unit_index, .upgrade = @intCast(index) },
            };
            const upgrade = findUpgrade(profile, id) orelse {
                check.report(.upgrade_not_on_card, at);
                continue;
            };
            const earlier = checked[0..index];
            if (std.mem.indexOfScalar(data.UpgradeId, earlier, id) != null) {
                check.report(.upgrade_repeated, at);
                continue;
            }
            if (upgrade.specialist) {
                specialists_count += 1;
                if (specialists_count == @as(u32, listed.models) + 1) specialist_over = at;
            }
            if (replacesTakenWeapon(profile, upgrade, earlier)) {
                check.report(.upgrades_replace_same_weapon, at);
            }
        }
        if (specialist_over) |at| {
            check.limit(.specialists_exceed_models, at, specialists_count, listed.models);
        }
    }

    fn slots(check: *Check, used: ArmySlotCounts, open: ArmySlotCounts) void {
        for (std.enums.values(data.ArmySlot)) |slot| {
            const at: ListLocation = .{ .slot = slot };
            check.limit(.slots_exceeded, at, slotCount(used, slot), slotCount(open, slot));
        }
    }
};

fn allows(faction_card: *const data.FactionCard, required: ?data.FactionCardId) bool {
    const id = required orelse return true;
    return id == faction_card.id;
}

/// ASHES OF THE UED: the Faction Card lets in Terran Units that are both Ground and Mechanical.
/// The server and the browser ask the same question.
pub fn infestedTerran(
    faction_card: *const data.FactionCard,
    profile: *const data.UnitProfile,
) bool {
    const printed = for (faction_card.abilities) |ability| {
        if (ability.id == .ashes_of_the_ued) break true;
    } else false;
    if (!printed or profile.faction != .terran) return false;
    var ground = false;
    var mechanical = false;
    for (profile.combat_tags) |tag| {
        if (tag == .ground) ground = true;
        if (tag == .mechanical) mechanical = true;
    }
    return ground and mechanical;
}

/// R-010: a scale's Vespene Gas limit is a tenth of its Mineral limit; Custom sets each.
pub fn limitsOf(settings: TableSettings) TableLimits {
    return switch (settings) {
        .scale => |scale| .{
            .minerals_max = data.engagement_scale.mineralsMax(scale),
            .gas_max = data.engagement_scale.mineralsMax(scale) *
                data.engagement_scale.gas_percent / 100,
        },
        .custom => |custom| .{ .minerals_max = custom.minerals_max, .gas_max = custom.gas_max },
    };
}

/// R-005, R-006: an upgrade without SPECIALIST takes the weapon from every model, so no other
/// upgrade can replace it. Specialist upgrades may share one: each goes on its own model.
fn replacesTakenWeapon(
    profile: *const data.UnitProfile,
    upgrade: *const Upgrade,
    earlier: []const data.UpgradeId,
) bool {
    for (upgrade.effects) |effect| {
        if (effect != .replace_weapon) continue;
        for (earlier) |id| {
            const other = findUpgrade(profile, id) orelse continue;
            if (upgrade.specialist and other.specialist) continue;
            if (replaces(other, effect.replace_weapon.replaced)) return true;
        }
    }
    return false;
}

fn replaces(upgrade: *const Upgrade, weapon: data.WeaponId) bool {
    for (upgrade.effects) |effect| {
        if (effect != .replace_weapon) continue;
        if (effect.replace_weapon.replaced == weapon) return true;
    }
    return false;
}

/// Every id of the rules version has a card: `data` checks it at compile time.
fn find(table: anytype, id: anytype) *const std.meta.Elem(@TypeOf(table)) {
    for (table) |*entry| {
        if (entry.id == id) return entry;
    }
    unreachable;
}

fn unitLine(profile: *const data.UnitProfile, unit: ListUnit) ListUnitLine {
    const option = compositionIndex(profile, unit.models) orelse
        return .{ .minerals = 0, .supply = 0 };
    var minerals: u32 = profile.composition[option].cost_minerals;
    const checked = unit.upgrades[0..@min(unit.upgrades.len, unit_upgrades_max)];
    for (checked, 0..) |id, index| {
        if (std.mem.indexOfScalar(data.UpgradeId, checked[0..index], id) != null) continue;
        const upgrade = findUpgrade(profile, id) orelse continue;
        assert(upgrade.cost_minerals.len == profile.composition.len);
        minerals += upgrade.cost_minerals[option];
    }
    // R-007: upgrades that change Supply do not count. R-008: Supply 0 takes no slot.
    const supply = bracketSupply(profile, unit.models);
    return .{ .minerals = minerals, .supply = supply };
}

fn compositionIndex(profile: *const data.UnitProfile, models: u8) ?usize {
    for (profile.composition, 0..) |option, index| {
        if (option.models == models) return index;
    }
    return null;
}

pub fn findUpgrade(profile: *const data.UnitProfile, id: data.UpgradeId) ?*const Upgrade {
    for (profile.upgrades) |*upgrade| {
        if (upgrade.id == id) return upgrade;
    }
    return null;
}

/// The Supply Value the card's profile gives `models` Models. Rules 9.1.6: at its starting
/// Models, also the Army Slots a Unit takes.
pub fn bracketSupply(profile: *const data.UnitProfile, models: u8) u8 {
    var supply: u8 = 0;
    var models_min_previous: u8 = 0;
    for (profile.supply) |bracket| {
        assert(bracket.models_min > models_min_previous);
        models_min_previous = bracket.models_min;
        if (bracket.models_min <= models) supply = bracket.supply;
    }
    return supply;
}

fn addSlots(counts: *ArmySlotCounts, slot: data.ArmySlot, amount: u16) void {
    switch (slot) {
        inline else => |tag| @field(counts, @tagName(tag)) += amount,
    }
}

fn slotCount(counts: ArmySlotCounts, slot: data.ArmySlot) u16 {
    return switch (slot) {
        inline else => |tag| @field(counts, @tagName(tag)),
    };
}

fn slotsOpen(
    tables: content.Tables,
    faction_card: ?*const data.FactionCard,
    tactical_cards: []const data.TacticalCardId,
) ArmySlotCounts {
    var open: ArmySlotCounts = .{};
    inline for (@typeInfo(ArmySlotCounts).@"struct".field_names) |name| {
        if (faction_card) |card| @field(open, name) = @field(card.slots, name);
        for (tactical_cards) |id| {
            @field(open, name) += @field(find(tables.tactical_cards, id).slots, name);
        }
    }
    return open;
}

fn gasSpent(
    tables: content.Tables,
    tactical_cards: []const data.TacticalCardId,
    selection: Selection,
) u32 {
    var gas: u32 = 0;
    for (tactical_cards) |id| gas += find(tables.tactical_cards, id).cost_gas;
    if (selection.creep_card) |id| gas += find(tables.creep_cards, id).cost_gas;
    if (selection.virus_card) |id| gas += find(tables.virus_cards, id).cost_gas;
    return gas;
}

const testing = std.testing;
const no_line: ListUnitLine = .{ .minerals = 0, .supply = 0 };
const standard: TableSettings = .{ .scale = .standard };

fn testReport(arena: Allocator, list: List) !ListReport {
    return validate(arena, drafted(list, standard), .current, standard);
}

fn testTotals(arena: Allocator, list: List) !Totals {
    return totals(arena, .current, .{
        .tactical_cards = list.tactical_cards,
        .creep_card = list.creep_card,
        .virus_card = list.virus_card,
        .units = list.units,
    }, standard);
}

/// A list with no Draft cards gets 2 Mission and 2 Deployment Cards of the table's scale
/// (Standard under Custom), so the tests below see only the rule they are about.
fn drafted(list: List, settings: TableSettings) List {
    if (list.mission_cards.len + list.deployment_cards.len > 0) return list;
    var full = list;
    switch (settings) {
        .scale => |scale| switch (scale) {
            .standard => {
                full.mission_cards = &.{ .supply_drop, .frontlines };
                full.deployment_cards = &.{ .typhoon, .gauntlet };
            },
            .skirmish => {
                full.mission_cards = &.{ .supply_drop_skirmish, .frontlines_skirmish };
                full.deployment_cards = &.{ .frontier, .power_lines };
            },
        },
        .custom => {
            full.mission_cards = &.{ .supply_drop, .frontlines };
            full.deployment_cards = &.{ .typhoon, .gauntlet };
        },
    }
    return full;
}

test "rulebook 9.1 Army Building Example is legal" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try testReport(arena.allocator(), .{
        .faction_card = .raynors_raiders,
        .tactical_cards = &.{
            .barracks,        .barracks_proxy, .factory,
            .orbital_command, .academy,        .engineering_bay,
        },
        .units = &.{
            .{ .profile = .marine, .models = 9 },
            .{ .profile = .marine, .models = 9 },
            .{ .profile = .marine, .models = 6 },
            .{ .profile = .marauder, .models = 4 },
            .{ .profile = .marauder, .models = 2 },
            .{ .profile = .jim_raynor, .models = 1 },
            .{ .profile = .medic, .models = 3 },
            .{ .profile = .medic, .models = 3 },
            .{ .profile = .goliath, .models = 1 },
        },
    });
    try testing.expectEqualSlices(ListViolation, &.{}, report.violations);
    try testing.expectEqual(ArmySlotCounts{
        .core = 8,
        .elite = 2,
        .support = 3,
        .hero = 1,
    }, report.slots_open);
    try testing.expectEqual(ArmySlotCounts{
        .core = 8,
        .elite = 2,
        .support = 2,
        .hero = 1,
    }, report.slots_used);
}

test "totals prices the rulebook example with no Faction Card, and sums Supply" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const units: []const ListUnit = &.{
        .{ .profile = .marine, .models = 9 },
        .{ .profile = .marine, .models = 9 },
        .{ .profile = .marine, .models = 6 },
        .{ .profile = .marauder, .models = 4 },
        .{ .profile = .marauder, .models = 2 },
        .{ .profile = .jim_raynor, .models = 1 },
        .{ .profile = .medic, .models = 3 },
        .{ .profile = .medic, .models = 3 },
        .{ .profile = .goliath, .models = 1 },
        .{ .profile = .marine, .models = 7 },
    };
    const cards: []const data.TacticalCardId = &.{
        .barracks, .barracks_proxy, .factory, .orbital_command, .academy, .engineering_bay,
    };
    const total = try totals(arena.allocator(), .current, .{
        .tactical_cards = cards,
        .units = units[0..9],
    }, standard);
    try testing.expectEqual(1760, total.minerals_spent);
    try testing.expectEqual(2000, total.minerals_max);
    try testing.expectEqual(195, total.gas_spent);
    try testing.expectEqual(200, total.gas_max);
    try testing.expectEqual(13, total.supply);
    try testing.expectEqual(9, total.units.len);
    // A composition the card does not offer counts for nothing, as in `validate`.
    const invalid = try totals(arena.allocator(), .current, .{ .units = units[9..] }, standard);
    try testing.expectEqualDeep(no_line, invalid.units[0]);
    try testing.expectEqual(0, invalid.supply);
}

test "limitsOf: a scale's Gas is a tenth of its Minerals, Custom sets each" {
    const scale: TableLimits = .{ .minerals_max = 2000, .gas_max = 200 };
    try testing.expectEqualDeep(scale, limitsOf(standard));
    const custom: TableSettings = .{ .custom = .{ .minerals_max = 3000, .gas_max = 40 } };
    const own: TableLimits = .{ .minerals_max = 3000, .gas_max = 40 };
    try testing.expectEqualDeep(own, limitsOf(custom));
}

/// Violations of a list checked with `settings`, compared exactly and in order.
fn expectViolations(
    expected: []const ListViolation,
    list: List,
    settings: TableSettings,
) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const full = drafted(list, settings);
    const report = try validate(arena.allocator(), full, .current, settings);
    try testing.expectEqualDeep(expected, report.violations);
}

fn expectLegal(list: List) !void {
    try expectViolations(&.{}, list, standard);
}

fn atUnit(rule: ListRule, unit: u16) ListViolation {
    return .{ .rule = rule, .at = .{ .unit = unit } };
}

fn atCard(rule: ListRule, card: u16) ListViolation {
    return .{ .rule = rule, .at = .{ .tactical_card = card } };
}

fn atCreep(rule: ListRule) ListViolation {
    return .{ .rule = rule, .at = .creep_card };
}

fn atUpgrade(rule: ListRule, unit: u16, upgrade: u16) ListViolation {
    return .{ .rule = rule, .at = .{ .upgrade = .{ .unit = unit, .upgrade = upgrade } } };
}

fn slotsExceeded(slot: data.ArmySlot, value: u32, limit: u32) ListViolation {
    return .{ .rule = .slots_exceeded, .at = .{ .slot = slot }, .value = value, .limit = limit };
}

const marines: []const ListUnit = &.{.{ .profile = .marine, .models = 6 }};
const zerglings: []const ListUnit = &.{.{ .profile = .zergling, .models = 12 }};

test "rulebook 9.1.2 example: Faction Card requirement" {
    var list: List = .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .units = &.{.{ .profile = .kerrigan_swarm_raptor, .models = 6 }},
    };
    try expectViolations(&.{atUnit(.unit_needs_faction_card, 0)}, list, standard);
    list.units = zerglings;
    try expectLegal(list);
}

test "rulebook 9.1.6 example: Army Slots by starting Supply Value" {
    var list: List = .{
        .faction_card = .kerrigans_swarm,
        .creep_card = .accelerating_creep,
        .units = &.{.{ .profile = .hydralisk, .models = 2 }},
    };
    try expectLegal(list);
    list.units = &.{.{ .profile = .hydralisk, .models = 4 }};
    try expectViolations(&.{slotsExceeded(.elite, 3, 2)}, list, standard);
    list.tactical_cards = &.{.hydralisk_den};
    try expectLegal(list);
}

test "unit of another Faction, or needing another Faction Card" {
    try expectViolations(&.{atUnit(.unit_wrong_faction, 0)}, .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .units = marines,
    }, standard);
    try expectViolations(&.{
        atUnit(.unit_needs_faction_card, 0),
        slotsExceeded(.hero, 1, 0),
    }, .{
        .faction_card = .terran_armed_forces,
        .units = &.{.{ .profile = .jim_raynor, .models = 1 }},
    }, standard);
}

test "Tactical Card of another Faction, or needing another Faction Card" {
    try expectViolations(&.{atCard(.tactical_card_wrong_faction, 0)}, .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{.spawning_pool},
        .units = marines,
    }, standard);
    try expectViolations(&.{atCard(.tactical_card_needs_faction_card, 0)}, .{
        .faction_card = .khalai,
        .tactical_cards = &.{.void_seeker},
        .units = &.{.{ .profile = .zealot, .models = 3 }},
    }, standard);
}

test "R-013 only Unique Tactical Cards may not repeat" {
    try expectViolations(&.{atCard(.tactical_card_unique_repeated, 1)}, .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{ .academy, .academy },
        .units = marines,
    }, standard);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try testReport(arena.allocator(), .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{ .barracks, .barracks, .barracks },
        .units = marines,
    });
    try testing.expectEqual(0, report.violations.len);
    try testing.expectEqual(6, report.slots_open.core);
}

test "R-012 Creep Card: required by Zerg Creep, priced in Vespene Gas" {
    try expectViolations(&.{atCreep(.creep_card_missing)}, .{
        .faction_card = .zerg_swarm,
        .units = zerglings,
    }, standard);
    try expectViolations(&.{atCreep(.creep_card_not_allowed)}, .{
        .faction_card = .terran_armed_forces,
        .creep_card = .accelerating_creep,
        .units = marines,
    }, standard);
    try expectViolations(&.{atCreep(.creep_card_needs_faction_card)}, .{
        .faction_card = .kerrigans_swarm,
        .creep_card = .reactive_creep,
        .units = zerglings,
    }, standard);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const list: List = .{
        .faction_card = .kerrigans_swarm,
        .creep_card = .malignant_creep,
        .units = zerglings,
    };
    const report = try testReport(arena.allocator(), list);
    try testing.expectEqual(0, report.violations.len);
    try testing.expect(report.creep_card_wanted);
    try testing.expectEqual(10, (try testTotals(arena.allocator(), list)).gas_spent);
}

fn atVirus(rule: ListRule) ListViolation {
    return .{ .rule = rule, .at = .virus_card };
}

test "INFESTATION: Stukov's Forces needs exactly one Virus Card" {
    const infested: []const ListUnit = &.{.{ .profile = .infested_marine, .models = 6 }};
    try expectViolations(&.{atVirus(.virus_card_missing)}, .{
        .faction_card = .stukovs_forces,
        .units = infested,
    }, standard);
    try expectViolations(&.{atVirus(.virus_card_not_allowed)}, .{
        .faction_card = .terran_armed_forces,
        .virus_card = .healing_pathogen,
        .units = marines,
    }, standard);
    try expectViolations(&.{atVirus(.virus_card_not_allowed)}, .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .virus_card = .weighted_pustule,
        .units = zerglings,
    }, standard);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const list: List = .{
        .faction_card = .stukovs_forces,
        .virus_card = .hungering_infestation,
        .units = infested,
    };
    const report = try testReport(arena.allocator(), list);
    try testing.expectEqual(0, report.violations.len);
    try testing.expect(report.virus_card_wanted);
    try testing.expect(!report.creep_card_wanted);
}

test "a Virus Card's Vespene Gas counts" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const selection: Selection = .{ .virus_card = .healing_pathogen };
    const spent = try totals(arena.allocator(), .current, selection, standard);
    const card = content.virusCard(.current, .healing_pathogen);
    try testing.expectEqual(card.cost_gas, spent.gas_spent);
}

test "ASHES OF THE UED: Ground Mechanical Terran Units join Stukov's Forces" {
    try expectLegal(.{
        .faction_card = .stukovs_forces,
        .virus_card = .healing_pathogen,
        .units = &.{
            .{ .profile = .goliath, .models = 1 },
            .{ .profile = .infested_marine, .models = 6 },
        },
    });
    try expectViolations(&.{atUnit(.unit_wrong_faction, 0)}, .{
        .faction_card = .stukovs_forces,
        .virus_card = .healing_pathogen,
        .units = marines,
    }, standard);
    try expectViolations(&.{
        atUnit(.unit_wrong_faction, 0),
        slotsExceeded(.elite, 2, 1),
    }, .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .units = &.{.{ .profile = .goliath, .models = 1 }},
    }, standard);
}

test "R-003 Unique unit may not repeat" {
    const raynor: ListUnit = .{ .profile = .jim_raynor, .models = 1 };
    try expectViolations(&.{
        atUnit(.unit_unique_repeated, 1),
        slotsExceeded(.hero, 2, 1),
    }, .{ .faction_card = .raynors_raiders, .units = &.{ raynor, raynor } }, standard);
}

test "R-004 exclusive units are reported once, on the later one" {
    const stealth: ListUnit = .{ .profile = .nova_stealth, .models = 1 };
    const assault: ListUnit = .{ .profile = .nova_assault, .models = 1 };
    for ([_][2]ListUnit{ .{ stealth, assault }, .{ assault, stealth } }) |units| {
        try expectViolations(&.{atUnit(.unit_exclusive, 1)}, .{
            .faction_card = .nova_covert_ops,
            .tactical_cards = &.{.supply_depot},
            .units = &units,
        }, standard);
    }
}

test "a Summoned Unit cannot be in an Army List" {
    try expectViolations(&.{atUnit(.summoned_unit, 1)}, .{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .marine, .models = 6 },
            .{ .profile = .auto_turret, .models = 1 },
        },
    }, standard);
}

test "a convention Unit takes the Rockstar slot, which no card opens" {
    try expectViolations(&.{slotsExceeded(.rockstar, 1, 0)}, .{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .marine, .models = 6 },
            .{ .profile = .tauren_marine, .models = 1 },
        },
    }, standard);
}

test "R-014 invalid composition counts for nothing" {
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .units = &.{.{ .profile = .marine, .models = 7, .upgrades = &.{.bayonet} }},
    };
    var expected = atUnit(.composition_invalid, 0);
    expected.value = 7;
    try expectViolations(&.{expected}, list, standard);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try testReport(arena.allocator(), list);
    const total = try testTotals(arena.allocator(), list);
    try testing.expectEqualDeep(no_line, total.units[0]);
    try testing.expectEqual(0, total.minerals_spent);
    try testing.expectEqual(0, report.slots_used.core);
}

test "R-007 an upgrade that changes Supply keeps the Army Slots" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .medic, .models = 3, .upgrades = &.{.advanced_medic_facilities} },
        },
    };
    const report = try testReport(arena.allocator(), list);
    try testing.expectEqual(1, (try testTotals(arena.allocator(), list)).units[0].supply);
    try testing.expectEqual(1, report.slots_used.support);
}

test "R-008 a Unit of starting Supply 0 needs no open Army Slot" {
    var profile = data.units[@backingInt(data.UnitProfileId.marine)];
    // Terran Armed Forces opens no hero slot.
    profile.slot = .hero;
    profile.supply = &.{.{ .models_min = 1, .supply = 0 }};
    var tables = content.tables(.current).*;
    tables.units = &.{profile};
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const list: List = .{ .faction_card = .terran_armed_forces, .units = marines };
    const full = drafted(list, standard);
    const report = try validateContent(arena.allocator(), tables, full, standard);
    try testing.expectEqual(0, report.violations.len);
    try testing.expectEqual(0, report.slots_used.hero);
}

test "R-015 cards of any Wave are allowed" {
    var profile = data.units[@backingInt(data.UnitProfileId.marine)];
    var faction_card = data.faction_cards[@backingInt(data.FactionCardId.terran_armed_forces)];
    var tactical_card = data.tactical_cards[@backingInt(data.TacticalCardId.barracks)];
    profile.wave = 255;
    faction_card.wave = 255;
    tactical_card.wave = 255;
    var tables = content.tables(.current).*;
    tables.units = &.{profile};
    tables.faction_cards = &.{faction_card};
    tables.tactical_cards = &.{tactical_card};
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try validateContent(arena.allocator(), tables, drafted(.{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{.barracks},
        .units = marines,
    }, standard), standard);
    try testing.expectEqual(0, report.violations.len);
}

test "R-016 an edited list is validated afresh with the table's settings" {
    var units = [_]ListUnit{.{ .profile = .marine, .models = 6 }};
    const list: List = .{ .faction_card = .terran_armed_forces, .units = &units };
    const table: TableSettings = .{ .custom = .{ .minerals_max = 200, .gas_max = 20 } };
    try expectViolations(&.{}, list, table);
    units[0].models = 9;
    try expectViolations(&.{
        .{ .rule = .minerals_exceeded, .value = 220, .limit = 200 },
    }, list, table);
    units[0].models = 6;
    try expectViolations(&.{}, list, table);
}

test "R-014 illegal Units still count toward Army Slots and Minerals" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // Wrong Faction: 170 for the Marines.
    const wrong_faction: List = .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .units = marines,
    };
    try testing.expectEqual(170, (try testTotals(arena.allocator(), wrong_faction)).minerals_spent);
    try testing.expectEqual(1, (try testReport(arena.allocator(), wrong_faction)).slots_used.core);
    // Repeated Unique: 280 each.
    const raynor: ListUnit = .{ .profile = .jim_raynor, .models = 1 };
    const repeated: List = .{ .faction_card = .raynors_raiders, .units = &.{ raynor, raynor } };
    try testing.expectEqual(560, (try testTotals(arena.allocator(), repeated)).minerals_spent);
    try testing.expectEqual(2, (try testReport(arena.allocator(), repeated)).slots_used.hero);
    // Excluded: both Novas are paid for.
    const stealth: ListUnit = .{ .profile = .nova_stealth, .models = 1 };
    const assault: ListUnit = .{ .profile = .nova_assault, .models = 1 };
    const excluded: List = .{
        .faction_card = .nova_covert_ops,
        .tactical_cards = &.{.supply_depot},
        .units = &.{ stealth, assault },
    };
    const total = try testTotals(arena.allocator(), excluded);
    const first = total.units[0].minerals;
    const second = total.units[1].minerals;
    try testing.expect(first > 0);
    try testing.expect(second > 0);
    try testing.expectEqual(first + second, total.minerals_spent);
    try testing.expectEqual(2, (try testReport(arena.allocator(), excluded)).slots_used.hero);
}

test "R-002 upgrades are priced by Composition Option, from the data" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const total = try testTotals(arena.allocator(), .{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .marine, .models = 9, .upgrades = &.{.bayonet} },
            .{ .profile = .marine, .models = 6, .upgrades = &.{.bayonet} },
        },
    });
    try testing.expectEqual(250, total.units[0].minerals);
    try testing.expectEqual(190, total.units[1].minerals);
}

test "upgrade not on the card, or repeated, costs nothing" {
    try expectViolations(&.{atUpgrade(.upgrade_not_on_card, 0, 0)}, .{
        .faction_card = .terran_armed_forces,
        .units = &.{.{ .profile = .marine, .models = 6, .upgrades = &.{.burrow_ambush} }},
    }, standard);
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .units = &.{.{ .profile = .marine, .models = 6, .upgrades = &.{ .agg_12, .agg_12 } }},
    };
    try expectViolations(&.{atUpgrade(.upgrade_repeated, 0, 1)}, list, standard);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(180, (try testTotals(arena.allocator(), list)).minerals_spent);
}

test "R-005 two upgrades replacing the same weapon" {
    const upgrades = [_]data.UpgradeId{ .haywire_missiles, .scatter_missiles };
    var units = [_]ListUnit{.{ .profile = .goliath, .models = 1, .upgrades = &upgrades }};
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &.{.factory},
        .units = &units,
    };
    try expectViolations(&.{atUpgrade(.upgrades_replace_same_weapon, 0, 1)}, list, standard);
    for (0..upgrades.len) |index| {
        units[0].upgrades = upgrades[index..][0..1];
        try expectLegal(list);
    }
}

test "two Specialist upgrades go on different models" {
    try expectLegal(.{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .marine, .models = 6, .upgrades = &.{ .agg_12, .rocket_launcher } },
        },
    });
}

/// Checks a one-model unit whose two upgrades both replace its "Rifle".
fn expectFixtureViolations(expected: []const ListViolation, specialist: [2]bool) !void {
    var profile = data.units[@backingInt(data.UnitProfileId.marine)];
    const replace_rifle: []const std.meta.Elem(@FieldType(Upgrade, "effects")) = &.{
        .{ .replace_weapon = .{ .replaced = profile.weapons[0].id, .weapon = profile.weapons[0] } },
    };
    const ids = [_]data.UpgradeId{ .agg_12, .rocket_launcher };
    var upgrades: [2]Upgrade = undefined;
    for (&upgrades, ids, specialist) |*upgrade, id, is_specialist| {
        upgrade.* = .{
            .id = id,
            .name = "Fixture",
            .cost_minerals = &.{0},
            .specialist = is_specialist,
            .effects = replace_rifle,
        };
    }
    profile.composition = &.{.{ .models = 1, .cost_minerals = 10 }};
    profile.upgrades = &upgrades;
    var tables = content.tables(.current).*;
    tables.units = &.{profile};
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try validateContent(arena.allocator(), tables, drafted(.{
        .faction_card = .terran_armed_forces,
        .units = &.{.{ .profile = .marine, .models = 1, .upgrades = &ids }},
    }, standard), standard);
    try testing.expectEqualDeep(expected, report.violations);
}

test "more Specialist upgrades than models" {
    var expected = atUpgrade(.specialists_exceed_models, 0, 1);
    expected.value = 2;
    expected.limit = 1;
    try expectFixtureViolations(&.{expected}, .{ true, true });
}

test "R-006 Specialist replacing a weapon every model loses" {
    const expected = &.{atUpgrade(.upgrades_replace_same_weapon, 0, 1)};
    try expectFixtureViolations(expected, .{ false, true });
    try expectFixtureViolations(expected, .{ true, false });
}

test "Mineral limit: custom, and by Engagement Scale" {
    const list: List = .{
        .faction_card = .raynors_raiders,
        .units = &.{
            .{ .profile = .jim_raynor, .models = 1 },
            .{ .profile = .marine, .models = 9 },
        },
    };
    var settings: TableSettings = .{ .custom = .{ .minerals_max = 499, .gas_max = 49 } };
    try expectViolations(&.{
        .{ .rule = .minerals_exceeded, .value = 500, .limit = 499 },
    }, list, settings);
    settings.custom.minerals_max = 500;
    try expectViolations(&.{}, list, settings);
    const skirmish: TableSettings = .{ .scale = .skirmish };
    const skirmish_limits: TableLimits = .{ .minerals_max = 1000, .gas_max = 100 };
    try testing.expectEqualDeep(skirmish_limits, limitsOf(skirmish));
}

test "R-010 Vespene Gas limit is a tenth of the Mineral limit, rounded down" {
    const barracks: [7]data.TacticalCardId = @splat(.barracks);
    var list: List = .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &barracks,
        .units = marines,
    };
    try expectViolations(&.{
        .{ .rule = .gas_exceeded, .value = 210, .limit = 200 },
    }, list, standard);
    list.tactical_cards = barracks[0..6];
    try expectLegal(list);
    try expectViolations(&.{
        .{ .rule = .gas_exceeded, .value = 180, .limit = 150 },
    }, list, .{ .custom = .{ .minerals_max = 1509, .gas_max = 150 } });
}

test "R-009 a list needs a unit" {
    try expectViolations(&.{.{ .rule = .no_units }}, .{
        .faction_card = .terran_armed_forces,
    }, standard);
}

/// How many violations of `rule` the list has; fails on any at index `unchecked` or later.
fn countRule(list: List, rule: ListRule, unchecked: u16) !u32 {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try testReport(arena.allocator(), list);
    var count: u32 = 0;
    for (report.violations) |violation| {
        if (violation.rule == rule) count += 1;
        switch (violation.at) {
            .unit => |index| try testing.expect(index < unchecked),
            .tactical_card => |index| try testing.expect(index < unchecked),
            .upgrade => |at| try testing.expect(at.upgrade < unchecked),
            else => {},
        }
    }
    return count;
}

test "soft limit: units" {
    // Wrong Faction, so every checked unit has a violation of its own.
    const units: [list_units_max + 1]ListUnit = @splat(.{ .profile = .marine, .models = 6 });
    var list: List = .{ .faction_card = .zerg_swarm, .units = units[0..list_units_max] };
    try testing.expectEqual(0, try countRule(list, .too_many_units, list_units_max));
    list.units = &units;
    try testing.expectEqual(1, try countRule(list, .too_many_units, list_units_max));
}

test "soft limit: Tactical Cards" {
    const max = list_tactical_cards_max;
    // Wrong Faction, so every checked card has a violation of its own.
    const cards: [max + 1]data.TacticalCardId = @splat(.spawning_pool);
    var list: List = .{ .faction_card = .terran_armed_forces, .tactical_cards = cards[0..max] };
    try testing.expectEqual(0, try countRule(list, .too_many_tactical_cards, max));
    list.tactical_cards = &cards;
    try testing.expectEqual(1, try countRule(list, .too_many_tactical_cards, max));
}

test "soft limit: upgrades on a unit" {
    const max = unit_upgrades_max;
    const upgrades: [max + 1]data.UpgradeId = @splat(.agg_12);
    var units = [_]ListUnit{.{ .profile = .marine, .models = 6, .upgrades = upgrades[0..max] }};
    const list: List = .{ .faction_card = .terran_armed_forces, .units = &units };
    try testing.expectEqual(0, try countRule(list, .too_many_upgrades, max));
    units[0].upgrades = &upgrades;
    try testing.expectEqual(1, try countRule(list, .too_many_upgrades, max));
}

test "violations come in rule order" {
    try expectViolations(&.{
        atUnit(.unit_wrong_faction, 1),
        .{ .rule = .composition_invalid, .at = .{ .unit = 0 }, .value = 5 },
        slotsExceeded(.core, 4, 3),
        .{ .rule = .minerals_exceeded, .value = 430, .limit = 100 },
    }, .{
        .faction_card = .terran_armed_forces,
        .units = &.{
            .{ .profile = .marine, .models = 5 },
            .{ .profile = .zergling, .models = 18 },
            .{ .profile = .marine, .models = 9 },
        },
    }, .{ .custom = .{ .minerals_max = 100, .gas_max = 10 } });
}

test "without a Faction Card the list is illegal, and nothing is checked against the card" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try validate(arena.allocator(), .{
        .faction_card = null,
        .creep_card = .accelerating_creep,
        .units = marines,
    }, .current, .{ .custom = .{ .minerals_max = 100, .gas_max = 1000 } });
    try testing.expectEqualDeep(&[_]ListViolation{
        .{ .rule = .faction_card_missing, .at = .faction_card },
        draftCount(.mission_cards_count, 0),
        draftCount(.deployment_cards_count, 0),
        .{ .rule = .minerals_exceeded, .value = 170, .limit = 100 },
    }, report.violations);
    try testing.expect(!report.creep_card_wanted);
}

test "every ListRule has a message" {
    inline for (@typeInfo(ListRule).@"enum".field_names) |name| {
        try testing.expect(@field(ListRule, name).message().len > 0);
    }
}

/// Violations of a list with exactly the given Draft cards, under `settings`.
fn expectDraftViolations(
    expected: []const ListViolation,
    missions: []const data.MissionCardId,
    deployments: []const data.DeploymentCardId,
    settings: TableSettings,
) !void {
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .units = marines,
        .mission_cards = missions,
        .deployment_cards = deployments,
    };
    // Zero cards of both kinds would be filled in by `drafted`; give those lists to validate.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const report = try validate(arena.allocator(), list, .current, settings);
    try testing.expectEqualDeep(expected, report.violations);
}

fn atDraft(rule: ListRule, at: ListLocation) ListViolation {
    return .{ .rule = rule, .at = at };
}

fn draftCount(rule: ListRule, count: u32) ListViolation {
    return .{ .rule = rule, .value = count, .limit = draft_cards_per_kind };
}

const two_missions: []const data.MissionCardId = &.{ .supply_drop, .frontlines };
const two_deployments: []const data.DeploymentCardId = &.{ .typhoon, .gauntlet };

test "R-011 an Army List holds 2 Mission and 2 Deployment Cards" {
    try expectDraftViolations(&.{}, two_missions, two_deployments, standard);
    try expectDraftViolations(&.{}, two_missions, two_deployments, .{ .custom = .{
        .minerals_max = 2000,
        .gas_max = 200,
    } });
    try expectDraftViolations(&.{
        draftCount(.mission_cards_count, 0),
        draftCount(.deployment_cards_count, 0),
    }, &.{}, &.{}, standard);
    try expectDraftViolations(&.{
        draftCount(.mission_cards_count, 1),
    }, two_missions[0..1], two_deployments, standard);
    const three: []const data.MissionCardId = &.{ .supply_drop, .frontlines, .hold_position };
    try expectDraftViolations(&.{
        draftCount(.mission_cards_count, 3),
    }, three, two_deployments, standard);
    const trio: []const data.DeploymentCardId = &.{ .typhoon, .gauntlet, .breach };
    try expectDraftViolations(&.{
        draftCount(.deployment_cards_count, 1),
    }, two_missions, trio[0..1], standard);
    try expectDraftViolations(&.{
        draftCount(.deployment_cards_count, 3),
    }, two_missions, trio, standard);
}

test "R-011 a Draft card may not repeat" {
    try expectDraftViolations(&.{
        atDraft(.mission_card_repeated, .{ .mission_card = 1 }),
        atDraft(.deployment_card_repeated, .{ .deployment_card = 1 }),
    }, &.{ .supply_drop, .supply_drop }, &.{ .typhoon, .typhoon }, standard);
}

test "R-011 an Army List for a scale takes only cards of that scale" {
    try expectDraftViolations(&.{
        atDraft(.mission_card_wrong_scale, .{ .mission_card = 1 }),
        atDraft(.deployment_card_wrong_scale, .{ .deployment_card = 0 }),
    }, &.{ .supply_drop, .frontlines_skirmish }, &.{ .frontier, .typhoon }, standard);
    try expectDraftViolations(&.{
        atDraft(.mission_card_wrong_scale, .{ .mission_card = 0 }),
    }, &.{ .supply_drop, .frontlines_skirmish }, &.{ .frontier, .power_lines }, .{
        .scale = .skirmish,
    });
}

test "R-011 under Custom limits all the cards share one scale" {
    const custom: TableSettings = .{ .custom = .{ .minerals_max = 2000, .gas_max = 200 } };
    try expectDraftViolations(&.{}, &.{ .supply_drop_skirmish, .frontlines_skirmish }, &.{
        .frontier,
        .power_lines,
    }, custom);
    try expectDraftViolations(&.{
        atDraft(.mission_card_wrong_scale, .{ .mission_card = 1 }),
        atDraft(.deployment_card_wrong_scale, .{ .deployment_card = 0 }),
    }, &.{ .supply_drop, .frontlines_skirmish }, &.{ .frontier, .typhoon }, custom);
}

test "only the first 2 Draft cards are checked one by one" {
    const missions: []const data.MissionCardId = &.{
        .supply_drop, .frontlines, .frontlines, .frontlines_skirmish,
    };
    try expectDraftViolations(&.{
        draftCount(.mission_cards_count, 4),
    }, missions, two_deployments, standard);
}

test "isDraftCard names the rules about Draft cards, and no other" {
    var count: u32 = 0;
    inline for (@typeInfo(ListRule).@"enum".field_names) |name| {
        if (@field(ListRule, name).isDraftCard()) count += 1;
    }
    try testing.expectEqual(6, count);
}

test "R-010 Custom limits: Vespene Gas is set apart from Minerals" {
    const barracks: [3]data.TacticalCardId = @splat(.barracks);
    const list: List = .{
        .faction_card = .terran_armed_forces,
        .tactical_cards = &barracks,
        .units = marines,
    };
    try expectViolations(&.{
        .{ .rule = .gas_exceeded, .value = 90, .limit = 7 },
    }, list, .{ .custom = .{ .minerals_max = 500, .gas_max = 7 } });
    try expectViolations(&.{}, list, .{ .custom = .{ .minerals_max = 500, .gas_max = 90 } });
}

test "a List parses from the JSON the web sends" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const full = try std.json.parseFromSliceLeaky(List, arena.allocator(),
        \\{"faction_card":"raynors_raiders","tactical_cards":["barracks"],"creep_card":null,
        \\"units":[{"profile":"marine","models":9,"upgrades":["agg_12"]}]}
    , .{});
    try testing.expectEqual(.agg_12, full.units[0].upgrades[0]);
    const bare = try std.json.parseFromSliceLeaky(
        List,
        arena.allocator(),
        "{\"faction_card\":\"khalai\"}",
        .{},
    );
    try testing.expectEqual(0, bare.units.len);
    // A list stored before it held Draft cards.
    try testing.expectEqual(0, bare.mission_cards.len);
    try testing.expectEqual(0, bare.deployment_cards.len);
    try testing.expectEqual(null, bare.creep_card);
}
