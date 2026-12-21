//! What a Fire Wall token does to a Unit that comes near it (Incinerator Gauntlets). Not in the
//! ability file: it needs the Exec that ability files stay away from (ADR-0001).

const ids = @import("../ids.zig");
const charge = @import("../actions/charge.zig");
const hits = @import("hits.zig");
const tokens = @import("tokens.zig");
const Exec = @import("../exec.zig").Exec;
const Token = @import("../token.zig").Token;

/// HITS 5 (1).
const hit_count = 5;
const hit_damage = 1;

/// The token goes before the move is carried out; `unit` takes HITS 5 (1) and, if it charged,
/// rolls no IMPACT. `floor` is where the HITS wait (`hits.queue`).
// ponytail: a path that crosses the token is judged after the move, so its HITS land then, not
// before it (the card says "before executing that move"); only which Model dies could differ.
pub fn burn(exec: *Exec, floor: usize, unit: ids.UnitId, token: Token) Exec.Error!void {
    try tokens.remove(exec, token);
    if (!exec.reader().onBattlefield(unit)) return;
    try hits.queue(exec, floor, .{
        .source = token.from_unit,
        .ability = .incinerator_gauntlets,
        .target = unit,
        .count = hit_count,
        .damage = hit_damage,
    });
    try charge.dropImpact(exec, unit);
}
