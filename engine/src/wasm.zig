//! Root of `engine.wasm`: exports only. The behaviour and the result-buffer format live in
//! `wasm_abi.zig`. The caller writes a JSON input into memory from `alloc`, calls an export with
//! (pointer, length), reads the length-prefixed result at the returned pointer, then hands both
//! buffers back with `free`. A null return means out of memory.

const std = @import("std");
const abi = @import("engine").wasm_abi;

const gpa = std.heap.wasm_allocator;

/// The browser has no log sink, and the default one does not build for wasm. The engine's
/// warnings report limits reached while resolving commands, which only the server does.
pub const std_options: std.Options = .{ .logFn = discardLog };

fn discardLog(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    _ = level;
    _ = scope;
    _ = format;
    _ = args;
}

export fn alloc(len: u32) ?[*]u8 {
    const bytes = gpa.alloc(u8, len) catch return null;
    return bytes.ptr;
}

export fn free(ptr: [*]u8, len: u32) void {
    gpa.free(ptr[0..len]);
}

export fn apply(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.applyJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn legalActions(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.legalActionsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn validateList(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.validateListJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn listTotals(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.listTotalsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn tableLimits(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.tableLimitsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn supply(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.supplyJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn checkMove(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.checkMoveJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn checkDeploy(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.checkDeployJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn placeFollowers(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.placeFollowersJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn checkFollowers(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.checkFollowersJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn moveReach(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.moveReachJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn visibleModels(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.visibleModelsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn measure(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.measureJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn validTargets(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.validTargetsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn blastCover(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.blastCoverJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn unitWeapons(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.unitWeaponsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn tokenBase(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.tokenBaseJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn chargeTargets(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.chargeTargetsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn usableAbilities(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.usableAbilitiesJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn eligibleReactions(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.eligibleReactionsJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn markerControl(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.markerControlJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn availableSupply(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.availableSupplyJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn hashView(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.hashViewJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn checkBattlefield(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.checkBattlefieldJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn lineOfSight(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.lineOfSightJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn clearanceObstacles(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.clearanceObstaclesJson(gpa, ptr[0..len]) catch return null;
    return result.ptr;
}
