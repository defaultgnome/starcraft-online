//! The Coherency distance around a Leading Model. Coherency Links are traced with the movement
//! geometry, not here.

const std = @import("std");
const assert = std.debug.assert;
const measure = @import("measure.zig");
const shapes = @import("shapes.zig");
const Circle = shapes.Circle;

/// The model is Wholly Within `distance` of the Leading Model.
pub fn modelInCoherencyRange(leader: Circle, model: Circle, distance: i32) bool {
    return shapes.circleWhollyWithin(model, leader, distance);
}

/// `models` is the whole Unit, the Leading Model at `leader_index`.
pub fn unitInCoherencyRange(models: []const Circle, leader_index: u16, distance: i32) bool {
    assert(leader_index < models.len);
    return measure.unitWhollyWithin(models, models[leader_index], distance);
}
