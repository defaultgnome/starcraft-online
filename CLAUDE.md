## Agent skills

### Issue tracker

Issues live in GitHub Issues (`gh` CLI). See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: one `GLOSSARY.md` + `docs/adr/` at repo root. See `docs/agents/domain.md`.

## Commits

Conventional Commits. Before pushing, run the project's test and lint gates.

## Coding standard

TigerStyle (Zig and TypeScript/SolidJS). Order of priority: safety, performance, developer experience.

- **Assertions:** assert preconditions, postconditions and invariants. Assert both what must hold and what must never hold. Split compound asserts (`assert(a); assert(b);`, not `assert(a and b)`).
- **Bounds:** every loop and queue has a fixed upper bound. No recursion.
- **Limits:** name each limit as a constant with its unit, and say which kind it is.
  - **Soft limit**: a player's actions can reach it. Reaching it degrades gracefully (evict the oldest, split the work, truncate, reject with a clear message). Report it once. Write the test that drives to the bound.
  - **Hard limit**: only a bug can reach it. Assert.
- **Memory:** allocate up front where possible; arenas reset per tick, per request or per frame. A hot loop allocates nothing.
- **Numbers:** a performance claim carries a measurement.
- **Functions:** at most 70 lines. Parent function owns control flow (`if`/`switch`); helpers stay pure and leaf-like.
- **Levels of abstraction:** one level per function; high-level functions call low-level ones, never mix them.
- **Types:** Zig: use explicitly sized types (`u32`, `u64`), not `usize`, unless the value is an index or length. TS: no `any`; narrow at trust boundaries.
- **Errors:** handle every error. Never discard one silently. What the player asked for and did not get is a Failure: one human message.
- **Tests:** logic gets a unit test. Keep the sim deterministic so it can be tested without a network or a clock.
- **Naming:** `snake_case` for variables and constants, `camelCase` for functions, `PascalCase` for types (Zig); standard TS conventions in TS. No abbreviations. Put units and qualifiers last (`latency_ms_max`, not `max_latency_ms`). Domain words come from `GLOSSARY.md`.
- **Files:** one concept per file; a second concept gets its own file. Zig: `snake_case.zig`, except a file that is itself a type (`PascalCase.zig`).
- **Ordering:** top to bottom, high level to low (`main` first). Imports, then file-wide private constants, then public declarations, then private helpers. Tests last.
- **Scope:** declare variables in the smallest scope. Compute values close to where they are used.
- **Comments:** explain *why*, not what. A comment states what the code does today; a plan belongs in a ticket.
- **Formatting:** `zig fmt` for Zig, the repo formatter for TS. Keep lines at 100 columns or fewer.
- **Dependencies:** don't take a dependency unless it is worth it (e.g. TanStack Query earns its place; a left-pad does not). Record non-obvious picks in an ADR.
- **Module:** build each module once to be reused everywhere it will be needed. One great module beats a hundred fast, bad ones.
