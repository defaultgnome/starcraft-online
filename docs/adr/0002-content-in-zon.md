# Content lives in ZON files typed by Zig structs

One `.zon` file per unit, card, mission and map (e.g. `data/units/terran/marauder.zon`). The Zig struct is the schema, and ids, keywords and statuses are enum literals, so `.abilities = .{ .concussive_shells }` only compiles if the ability exists. That replaces a separate data-vs-code check. Comments are allowed, so errata notes sit next to the value (`// FAQ 1.3: was 20`). `zig build` emits `data-<rules_version>.json` and `data.d.ts` for the browser.

## Considered options

- **JSON + JSON Schema** (the original lean). Better editor help, but a second schema to keep in sync and no compile-time link to ability ids.

## Consequences

- ZON still changes between Zig releases; handled by pinning Zig ([ADR-0018](0018-zig-pinned.md)).
- Data is embedded in the binary. Start with comptime `@import`; switch to `std.zon.parse` in a build step if build times hurt (same files, same types).
