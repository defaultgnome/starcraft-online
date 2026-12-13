//! Whether a Unit is In Coherency: every Model Wholly Within the Coherency distance of the Leading
//! Model and joined to it by Coherency Links.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("limits.zig");
const measure = @import("measure.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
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

/// A token may stand in as one extra Model. `obstacles` are the Unit's own, built to pass
/// through the enemy Units it is Engaged with.
pub fn unitInCoherency(
    obstacles: *const obstacle_types.Obstacles,
    models: []const Circle,
    leader_index: u16,
) bool {
    return modelsInCoherency(obstacles, models, leader_index).count() == models.len;
}

pub const Models = std.StaticBitSet(limits.unit_model_count_max + 1);

/// The Models In Coherency: the Leading Model, and each one Wholly Within the distance that a
/// chain of Coherency Links through such Models joins to it. Arguments as `unitInCoherency`.
pub fn modelsInCoherency(
    obstacles: *const obstacle_types.Obstacles,
    models: []const Circle,
    leader_index: u16,
) Models {
    assert(leader_index < models.len);
    assert(models.len <= limits.unit_model_count_max + 1);
    const distance = obstacles.mover.coherency_distance;
    var queue: [limits.unit_model_count_max + 1]u16 = undefined;
    var linked: Models = .empty;
    queue[0] = leader_index;
    linked.set(leader_index);
    var count: usize = 1;
    var next: usize = 0;
    while (next < count) : (next += 1) {
        const from = models[queue[next]].centre;
        for (models, 0..) |model, index| {
            if (linked.isSet(index)) continue;
            if (!modelInCoherencyRange(models[leader_index], model, distance)) continue;
            if (!traverse.linkClear(obstacles, from, model.centre)) continue;
            linked.set(index);
            queue[count] = @intCast(index);
            count += 1;
        }
    }
    return linked;
}
