//! Server entry point: wiring only. Builds the implementations, injects them, starts.

const std = @import("std");
const engine = @import("engine");
const envelope = @import("envelope");

pub fn main() void {
    // Nothing to wire yet: there is no listener, so the server reports its rules version and exits.
    std.log.info("starcraft-online server, rules version {s}; no listener yet", .{
        engine.RulesVersion.current.label(),
    });
}

test {
    _ = envelope;
}
