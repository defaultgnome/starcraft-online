//! Root of `engine.wasm`: exports only. The behaviour and the result-buffer format live in
//! `wasm_abi.zig`. The caller writes a JSON input into memory from `alloc`, calls an export with
//! (pointer, length), reads the length-prefixed result at the returned pointer, then hands both
//! buffers back with `free`. A null return means out of memory. Each entry of
//! `wasm_abi.queries` is exported under its name; its input names the view by a `setView`
//! handle.

const std = @import("std");
const abi = @import("engine").wasm_abi;

const gpa = std.heap.wasm_allocator;

/// The views `setView` holds. The browser is single-threaded, so one store serves every call.
var views: abi.ViewStore = .{};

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

comptime {
    for (abi.queries) |entry| @export(&Export(entry).run, .{ .name = entry.name });
}

fn Export(comptime entry: anytype) type {
    return struct {
        fn run(ptr: [*]const u8, len: u32) callconv(.c) ?[*]u8 {
            const result = abi.exportJson(entry, gpa, &views, ptr[0..len]) catch return null;
            return result.ptr;
        }
    };
}

export fn alloc(len: u32) ?[*]u8 {
    const bytes = gpa.alloc(u8, len) catch return null;
    return bytes.ptr;
}

export fn free(ptr: [*]u8, len: u32) void {
    gpa.free(ptr[0..len]);
}

export fn setView(ptr: [*]const u8, len: u32) ?[*]u8 {
    const result = abi.setViewJson(gpa, &views, ptr[0..len]) catch return null;
    return result.ptr;
}

export fn dropView(handle: u32) void {
    views.drop(handle);
}
