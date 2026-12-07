# Abilities are Zig functions on a `Ctx` API, not data

Each unit or card ability is a Zig function registered under an `AbilityId` enum. Data files hold only stats, points, keywords, display text and the ids of a unit's abilities. Ability code never gets `*Game`: reads are free, and changes go only through `Ctx` methods that emit events. We chose this because the lead engineer enters all content, so a data-driven effect schema would be a loader and a mini-language with no non-programmer to serve. Code is readable, checked by the compiler and debuggable, and the weirdest cards (Concussive Shells, Admiral of the Infested, Coordinated Strike) are just code.

## Considered options

- **Pure data.** Breaks on one-off timing and targeting: reactions during the enemy turn, range measured from another unit.
- **Data + effect primitives + named hooks** (the original lean). Still needs a schema and a loader, and the rare cases end up as code anyway.
- **A scripting DSL.** A language to design, implement and debug.

## Consequences

- `Ctx` change methods are append-only: never change what one means, add `addDice_v2` instead. This keeps old replays and the per-player `view()` ([ADR-0012](0012-hidden-info-per-player-view.md)) sound.
- Errata to an ability = a `ctx.before(.vX)` branch inside its function ([ADR-0003](0003-one-rules-version-one-binary.md)).
- The exact `Ctx` shape is deferred; the product lead's weirdest cards (PRODUCT B2) are its stress test.
