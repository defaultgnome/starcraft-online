# Coding standards

TigerStyle (Zig and TypeScript/SolidJS). Order of priority: safety, performance, developer
experience.

Rules marked **(checked)** are enforced by `scripts/check.sh`; the reviewer applies the rest.

## Safety

- **Assertions:** assert preconditions, postconditions and invariants. Assert both what must hold
  and what must never hold. Split compound asserts (`assert(a); assert(b);`, not
  `assert(a and b)`).
- **Trust boundaries:** input from the browser, the wire or the database is validated and returns
  an error. Assertions guard only what a bug can break (they vanish in ReleaseFast and
  ReleaseSmall).
- **Bounds:** every loop and queue has a fixed upper bound. No recursion.
- **Limits:** name each limit as a constant with its unit, and say which kind it is.
  - **Soft limit**: a player's actions can reach it. Reaching it degrades gracefully (evict the
    oldest, split the work, truncate, reject with a clear message). Report it once. Write the test
    that drives to the bound.
  - **Hard limit**: only a bug can reach it. Assert.
- **Errors:** handle every error. Never discard one silently. What the player asked for and did not
  get is a Failure: one human message.
- **Types:** Zig: explicitly sized types (`u32`, `u64`), not `usize`, unless the value is an index
  or length. TS: no `any`; narrow at trust boundaries.

## Performance

- **Memory:** allocate up front where possible; arenas reset per tick, per request or per frame. A
  hot loop allocates nothing.
- **Numbers:** a performance claim carries a measurement.

## Shape

- **Functions:** at most 70 lines **(checked)**: exactly in Zig; in web via Biome's
  `noExcessiveLinesPerFunction` (approximate: counts body lines, can undercount nested closures;
  test files exempt). Parent function owns control flow (`if`/`switch`); helpers stay pure and
  leaf-like.
- **Levels of abstraction:** one level per function; high-level functions call low-level ones.
- **Files:** one concept per file; a second concept gets its own file. Zig: `snake_case.zig`,
  except a file that is itself a type (`PascalCase.zig`).
- **Ordering:** top to bottom, high level to low (`main` first). Imports, then file-wide private
  constants, then public declarations, then private helpers. Tests last.
- **Module:** build each module once, reused everywhere it is needed.

## Naming

- Zig: `snake_case` variables and constants, `camelCase` functions, `PascalCase` types. TS:
  standard conventions.
- No abbreviations. Units and qualifiers last (`latency_ms_max`, not `max_latency_ms`).
- Domain words come from `GLOSSARY.md`. A new domain word gets a glossary entry in the same change.

## UI components

- A reused component picks its look through these props, not through boolean flags or CSS class
  names at the call site:
  - `variant`: shape (`Button`: `default`, `cta`).
  - `color`: meaning (`primary`, `secondary`, `danger`), drawn by the faction theme.
  - `size`: `small`, `medium`, `large`. A component offers only the values a screen needs.

## Tests

- Logic gets a unit test. The sim stays deterministic so it is tested without a network or a clock.
- Test placement: `src/**/*_test.zig` is white-box and sits beside its source; `engine/tests/**` goes only through the public interface.

## Formatting

- `zig fmt` for Zig, Biome for TS **(checked)**. Lines at 100 columns or fewer **(checked)**.

## Comments

- A comment states why, and what the code does today. A plan belongs in a GitHub issue.

## Dependencies

- Take a dependency only when it earns its place (TanStack Query does; a left-pad does not).
- Record non-obvious picks in an ADR.
- No deprecated functions or components unless there is no other choice; then a comment says why.
