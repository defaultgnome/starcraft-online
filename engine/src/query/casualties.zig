//! What the defender may pick while casualties are asked.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const casualties = @import("../attack/casualties.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");

pub const CasualtyChoices = casualties.CasualtyChoices;

pub const Error = scene.Error || error{ NoCasualtiesAsked, IllegalPick };

/// The Casualties Decision on top of `view`, after `picked`.
pub fn casualtyChoices(
    arena: Allocator,
    view: *const GameView,
    picked: []const ids.ModelIndex,
) Error!CasualtyChoices {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (view.decisions.len == 0) return error.NoCasualtiesAsked;
    const asked = switch (view.decisions[view.decisions.len - 1]) {
        .casualties => |asked| asked,
        else => return error.NoCasualtiesAsked,
    };
    const unit = view.findUnit(asked.unit) orelse return error.UnknownUnit;
    if (!unit.onBattlefield()) return error.UnitNotOnBattlefield;
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try casualties.choicesAfter(&reader, asked, picked);
    try scratch.check();
    return found;
}
