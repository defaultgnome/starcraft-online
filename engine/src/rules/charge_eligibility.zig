//! Who may declare a Charge (rules 8.7.7 and Part 11), whatever it is declared against.

const ids = @import("../ids.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

/// Why `unit` may not declare a Charge now, or null: it flies, prints Decoy, is BURROWED (an
/// ability takes that off first), is in SIEGE MODE, or is Engaged. The Disengage penalty (rules
/// 8.5.4) bars the Charge Action, not an ability's Charge, so it is the Action's to check
/// (`action.unitActionsInPhase`). The Reader needs a `scratch`: Engagement looks at the Board.
pub fn chargeRefusal(reader: *const Reader, unit: ids.UnitId) ?Rejection {
    if (reader.hasTag(unit, .flying)) return .not_eligible_now;
    // The Decoy ability: it cannot perform a Charge Action.
    if (reader.printsAbility(unit, .decoy)) return .not_eligible_now;
    if (reader.unit(unit).statuses.burrowed) return .not_eligible_now;
    // R-202: an ability's Charge too.
    if (reader.unit(unit).statuses.siege_mode) return .not_eligible_now;
    if (reader.engaged(unit)) return .unit_engaged;
    return null;
}
