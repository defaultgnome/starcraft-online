//! The Decision stack and the Resolutions waiting on it, paired (ADR-0005). This is the only file
//! that writes `State.resolving`, reads `waits_on_depth` or emits `decision_pushed` and
//! `decision_resolved`. A Resolution waits at a depth: it resumes once the stack is no deeper
//! than that, and it is paired with a Decision when the Decision is pushed right after it.

const std = @import("std");
const assert = std.debug.assert;
const applying = @import("apply.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Exec = @import("exec.zig").Exec;
const Resolution = @import("resolution.zig").Resolution;
const State = @import("state.zig").State;

const depth_max = applying.decision_stack_depth_max;

/// What waits on the Decision `ask` pushes.
pub const Then = union(enum) {
    /// A Decision alone: an activation, a unit turn, a first activation.
    nothing,
    /// Its handler takes it back with `answer`.
    answer: Resolution.Kind,
    /// `next` returns it once the Decision is gone (a reaction offer, a Borrowed Action).
    @"resume": Resolution.Kind,
};

pub fn Payload(comptime tag: Resolution.Tag) type {
    return @FieldType(Resolution.Kind, @tagName(tag));
}

/// Where both stacks stood, to find what changed or to slip a Decision beneath the rest.
pub const Mark = struct {
    decision_count: usize,
    resolution_count: usize,
};

/// The Resolution first, then the Decision, so that the Resolution waits on it.
pub fn ask(exec: *Exec, decision: Decision, then: Then) Exec.Error!void {
    switch (then) {
        .nothing => {},
        .answer => |kind| try push(exec, kind, .with_answer),
        .@"resume" => |kind| try push(exec, kind, .when_gone),
    }
    try exec.emit(.{ .decision_pushed = decision });
    assert(exec.view().decisions.len <= depth_max);
    if (then == .answer) {
        const held = exec.state.resolving;
        assert(held[held.len - 1].waits_on_depth == exec.view().decisions.len);
    }
}

/// A Resolution with no Decision of its own. It resumes once no Decision is left above the stack
/// as it is now: at once if none is pushed.
pub fn wait(exec: *Exec, kind: Resolution.Kind) Exec.Error!void {
    try push(exec, kind, .when_gone);
}

/// As `wait`, but placed at `floor` (the Resolution stack's length when an ability started) and
/// resuming once the lowest Decision asked since has been answered.
pub fn waitAt(exec: *Exec, floor: usize, kind: Resolution.Kind) Exec.Error!void {
    const held = exec.state.resolving;
    assert(floor <= held.len);
    assert(held.len < depth_max);
    var waits_on_depth: u8 = @intCast(exec.view().decisions.len + 1);
    for (held[floor..]) |above| waits_on_depth = @min(waits_on_depth, above.waits_on_depth);
    if (floor > 0) assert(waits_on_depth >= held[floor - 1].waits_on_depth);
    const queued: Resolution = .{ .waits_on_depth = waits_on_depth, .kind = kind };
    exec.state.resolving = try std.mem.concat(exec.arena, Resolution, &.{
        held[0..floor],
        &.{queued},
        held[floor..],
    });
}

/// Answers the Decision on top and takes back the Resolution `ask(.answer)` paired with it.
pub fn answer(exec: *Exec, comptime tag: Resolution.Tag) Exec.Error!Payload(tag) {
    const taken = peekResolution(exec, tag).*;
    try exec.emit(.decision_resolved);
    exec.state.resolving = exec.state.resolving[0 .. exec.state.resolving.len - 1];
    return @field(taken.kind, @tagName(tag));
}

/// The Resolution `answer` will take, to check the command against before answering.
pub fn peek(exec: *const Exec, comptime tag: Resolution.Tag) *const Payload(tag) {
    return &@field(peekResolution(exec, tag).kind, @tagName(tag));
}

/// Pops a Decision that nothing takes the answer of.
pub fn dismiss(exec: *Exec) Exec.Error!void {
    assert(exec.view().decisions.len > 0);
    const held = exec.state.resolving;
    if (held.len > 0 and held[held.len - 1].waits_on_depth == exec.view().decisions.len) {
        assert(held[held.len - 1].resumes == .when_gone);
    }
    try exec.emit(.decision_resolved);
}

/// Undoes a `wait` nothing came of.
pub fn drop(exec: *Exec, comptime tag: Resolution.Tag) Payload(tag) {
    const held = exec.state.resolving;
    assert(held.len > 0);
    assert(held[held.len - 1].kind == tag);
    exec.state.resolving = held[0 .. held.len - 1];
    return @field(held[held.len - 1].kind, @tagName(tag));
}

/// What `step` resumes: the top Resolution, once no Decision is left above it.
pub fn next(exec: *Exec) ?Resolution {
    const held = exec.state.resolving;
    if (held.len == 0) return null;
    const resolution = held[held.len - 1];
    if (resolution.waits_on_depth <= exec.view().decisions.len) return null;
    // An `.answer` Resolution is left with its Decision gone: its handler never took it.
    assert(resolution.resumes == .when_gone);
    exec.state.resolving = held[0 .. held.len - 1];
    return resolution;
}

/// The payload of the top Resolution, changed in place, while its Decision is unanswered; null
/// when the top Resolution is not `tag` or its Decision is answered.
pub fn paired(exec: *Exec, comptime tag: Resolution.Tag) Exec.Error!?*Payload(tag) {
    const held = exec.state.resolving;
    if (held.len == 0) return null;
    // Equal only while its Decision is unanswered.
    if (held[held.len - 1].waits_on_depth != exec.view().decisions.len) return null;
    if (held[held.len - 1].kind != tag) return null;
    const resolving = try writable(exec);
    return &@field(resolving[resolving.len - 1].kind, @tagName(tag));
}

/// The Resolutions, copied and installed: `step` works on a copy of the State, so a slice is
/// copied before it is written.
pub fn writable(exec: *Exec) Exec.Error![]Resolution {
    const resolving = try exec.arena.dupe(Resolution, exec.state.resolving);
    exec.state.resolving = resolving;
    return resolving;
}

pub fn mark(exec: *const Exec) Mark {
    return .{
        .decision_count = exec.view().decisions.len,
        .resolution_count = exec.state.resolving.len,
    };
}

/// Whether a Resolution came or went since `at`.
pub fn changedSince(exec: *const Exec, at: Mark) bool {
    return exec.state.resolving.len != at.resolution_count;
}

/// Removes the Resolution at `index`; the rest keep their depths.
pub fn take(exec: *Exec, index: usize, comptime tag: Resolution.Tag) Exec.Error!Payload(tag) {
    const held = exec.state.resolving;
    assert(index < held.len);
    assert(held[index].kind == tag);
    exec.state.resolving = try std.mem.concat(exec.arena, Resolution, &.{
        held[0..index],
        held[index + 1 ..],
    });
    return @field(held[index].kind, @tagName(tag));
}

/// Slips `decision` and its waiting Resolution beneath every Decision pushed since `at`, and
/// beneath the Resolutions above `at.resolution_count`, which then wait one deeper.
pub fn askBeneath(
    exec: *Exec,
    at: Mark,
    decision: Decision,
    waiting: Resolution.Kind,
) Exec.Error!void {
    assert(at.decision_count <= exec.view().decisions.len);
    assert(at.resolution_count <= exec.state.resolving.len);
    const count = exec.view().decisions.len - at.decision_count;
    assert(count < depth_max);
    var lifted: [depth_max]Decision = undefined;
    @memcpy(lifted[0..count], exec.view().decisions[at.decision_count..]);
    for (0..count) |_| try exec.emit(.decision_resolved);
    const above = try exec.arena.dupe(Resolution, exec.state.resolving[at.resolution_count..]);
    exec.state.resolving = exec.state.resolving[0..at.resolution_count];
    try exec.emit(.{ .decision_pushed = decision });
    try wait(exec, waiting);
    for (lifted[0..count]) |each| try exec.emit(.{ .decision_pushed = each });
    const held = exec.state.resolving;
    assert(held.len + above.len <= depth_max);
    const resolving = try std.mem.concat(exec.arena, Resolution, &.{ held, above });
    // Each now has the Decision beneath it too.
    for (resolving[held.len..]) |*resolution| resolution.waits_on_depth += 1;
    exec.state.resolving = resolving;
}

fn push(exec: *Exec, kind: Resolution.Kind, resumes: Resolution.Resumes) Exec.Error!void {
    const held = exec.state.resolving;
    assert(held.len < depth_max);
    assert(exec.view().decisions.len <= depth_max);
    const waits_on_depth: u8 = @intCast(exec.view().decisions.len + 1);
    if (held.len > 0) assert(waits_on_depth >= held[held.len - 1].waits_on_depth);
    const resolving = try exec.arena.alloc(Resolution, held.len + 1);
    @memcpy(resolving[0..held.len], held);
    resolving[held.len] = .{ .waits_on_depth = waits_on_depth, .kind = kind, .resumes = resumes };
    exec.state.resolving = resolving;
}

/// Whether the top Resolution is `tag`, taken with the answer, and paired with the Decision on
/// top. A handler checks it where a command could meet a pairing that was never made.
pub fn pairedWith(exec: *const Exec, comptime tag: Resolution.Tag) bool {
    const held = exec.state.resolving;
    if (held.len == 0 or exec.view().decisions.len == 0) return false;
    const resolution = held[held.len - 1];
    if (resolution.kind != tag) return false;
    if (resolution.resumes != .with_answer) return false;
    return resolution.waits_on_depth == exec.view().decisions.len;
}

/// The Resolution on top, paired with the Decision on top and waiting for its answer.
fn peekResolution(exec: *const Exec, comptime tag: Resolution.Tag) *const Resolution {
    const held = exec.state.resolving;
    // No Resolution waits: the Decision on top was asked with `.nothing`.
    assert(held.len > 0);
    const resolution = &held[held.len - 1];
    // Another handler's Resolution is on top: the Decision was asked with the wrong kind.
    assert(resolution.kind == tag);
    // It was waited or asked to resume, so `next` takes it, not the handler.
    assert(resolution.resumes == .with_answer);
    // Its Decision is not the one on top, or was popped without it.
    assert(resolution.waits_on_depth == exec.view().decisions.len);
    assert(exec.view().decisions.len > 0);
    return resolution;
}

fn testExec(arena: std.mem.Allocator, state: *State) !Exec {
    state.* = try @import("game.zig").handBuiltGame(arena, .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    }, .current, 42);
    return Exec.init(arena, state);
}

fn choice(player: u8, option_count: u8) Decision {
    return .{ .choice = .{ .player = player, .option_count = option_count, .option_default = 0 } };
}

fn ranged(unit: u16) Resolution.Kind {
    return .{ .ranged_attack = .{ .unit = unit } };
}

fn expectEvents(exec: *const Exec, expected: []const std.meta.Tag(Event)) !void {
    try std.testing.expectEqual(expected.len, exec.events.items.len);
    for (expected, exec.events.items) |want, got| {
        try std.testing.expectEqual(want, std.meta.activeTag(got));
    }
}

test "a wait resumes at once, or once the Decision asked above it is gone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    try wait(&exec, ranged(1));
    try std.testing.expect(next(&exec) != null);
    try std.testing.expectEqual(0, state.resolving.len);
    try wait(&exec, ranged(2));
    try ask(&exec, .{ .activation = .{ .player = 1 } }, .nothing);
    try std.testing.expect(next(&exec) == null);
    try dismiss(&exec);
    try std.testing.expectEqual(2, next(&exec).?.kind.ranged_attack.unit);
    try std.testing.expect(next(&exec) == null);
}

test "an answered Decision hands back its Resolution and leaves both stacks as they were" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    const before = mark(&exec);
    try ask(&exec, choice(0, 2), .{ .answer = ranged(7) });
    try std.testing.expectEqual(7, peek(&exec, .ranged_attack).unit);
    try std.testing.expectEqual(7, (try answer(&exec, .ranged_attack)).unit);
    try std.testing.expectEqual(before, mark(&exec));
    try expectEvents(&exec, &.{ .decision_pushed, .decision_resolved });
}

test "a Resolution asked to resume waits until its Decision is dismissed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    try ask(&exec, choice(0, 2), .{ .@"resume" = ranged(3) });
    try std.testing.expect(next(&exec) == null);
    try std.testing.expect((try paired(&exec, .ranged_attack)) != null);
    try dismiss(&exec);
    try std.testing.expect((try paired(&exec, .ranged_attack)) == null);
    try std.testing.expectEqual(3, next(&exec).?.kind.ranged_attack.unit);
}

test "a Decision slipped beneath the others resumes after them, and its wait before the rest" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    const depth = exec.view().decisions.len;
    const at = mark(&exec);
    try wait(&exec, ranged(1));
    try ask(&exec, choice(0, 2), .nothing);
    try ask(&exec, choice(1, 3), .{ .@"resume" = ranged(2) });
    exec.events.clearRetainingCapacity();
    _ = try take(&exec, at.resolution_count, .ranged_attack);
    try askBeneath(&exec, at, choice(0, 9), ranged(1));
    try expectEvents(&exec, &.{
        .decision_resolved,
        .decision_resolved,
        .decision_pushed,
        .decision_pushed,
        .decision_pushed,
    });
    const decisions = exec.view().decisions;
    try std.testing.expectEqual(9, decisions[depth].choice.option_count);
    try std.testing.expectEqual(2, decisions[depth + 1].choice.option_count);
    try std.testing.expectEqual(3, decisions[depth + 2].choice.option_count);
    try std.testing.expect(next(&exec) == null);
    try dismiss(&exec);
    try std.testing.expectEqual(2, next(&exec).?.kind.ranged_attack.unit);
    try std.testing.expect(next(&exec) == null);
    try dismiss(&exec);
    // The Decision slipped in stays: its own wait resumes with it on top.
    try std.testing.expectEqual(1, next(&exec).?.kind.ranged_attack.unit);
}

test "a wait placed below an ability's Choice resumes only after that Choice is answered" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    const floor = state.resolving.len;
    try ask(&exec, choice(0, 2), .{ .answer = ranged(5) });
    try waitAt(&exec, floor, .{ .hits = .{ .entries = &.{} } });
    try std.testing.expect(state.resolving[floor].kind == .hits);
    try std.testing.expect(next(&exec) == null);
    _ = try answer(&exec, .ranged_attack);
    try std.testing.expect(next(&exec).?.kind == .hits);
}

test "changedSince sees a Resolution come and go" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    const at = mark(&exec);
    try std.testing.expect(!changedSince(&exec, at));
    try wait(&exec, ranged(1));
    try std.testing.expect(changedSince(&exec, at));
    try std.testing.expectEqual(1, drop(&exec, .ranged_attack).unit);
    try std.testing.expect(!changedSince(&exec, at));
}

test "writable and paired change a copy, never the slice a rejected command restores" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    try ask(&exec, choice(0, 2), .{ .@"resume" = ranged(3) });
    const original = state.resolving;
    const copy = try writable(&exec);
    copy[0].kind.ranged_attack.unit = 8;
    try std.testing.expectEqual(3, original[0].kind.ranged_attack.unit);
    try std.testing.expect(original.ptr != state.resolving.ptr);
    const open = (try paired(&exec, .ranged_attack)).?;
    open.unit = 9;
    try std.testing.expectEqual(3, original[0].kind.ranged_attack.unit);
    try std.testing.expectEqual(8, copy[0].kind.ranged_attack.unit);
    try std.testing.expectEqual(9, state.resolving[0].kind.ranged_attack.unit);
}

test "pairedWith is true only for a Resolution taken with the answer under its Decision" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state: State = undefined;
    var exec = try testExec(arena.allocator(), &state);
    try std.testing.expect(!pairedWith(&exec, .ranged_attack));
    try ask(&exec, choice(0, 2), .{ .@"resume" = ranged(3) });
    try std.testing.expect(!pairedWith(&exec, .ranged_attack));
    try dismiss(&exec);
    _ = next(&exec).?;
    try ask(&exec, choice(0, 2), .{ .answer = ranged(4) });
    try std.testing.expect(pairedWith(&exec, .ranged_attack));
    try std.testing.expect(!pairedWith(&exec, .hits));
}
