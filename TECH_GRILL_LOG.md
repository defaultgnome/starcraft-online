# Tech grilling log

Running record of the interactive grilling of `TECH_QUESTIONNAIRE.md` (one question at a time, `/mattpocock-skills:grill-me`). Decisions here feed `ARCHITECTURE.md` once the session is done.

**Status (2026-12-06):** stopped partway through T1. Resume at **T1.4**, which is asked and waiting for an answer.
**Product answers:** `PRODUCT_QUESTIONNAIRE.md` is still blank, so questions marked ⇄ wait for it.

---

## Decided

### T1.1: How abilities are described → Zig functions on a `Ctx` API

Changed from the ★ option (data plus building blocks plus hooks) after discussion.

- Each ability is a Zig function in `engine/src/abilities/<faction>.zig`, registered under an ability id. `AbilityId` is an enum, so the compiler catches a missing implementation.
- Ability code never gets `*Game`. It gets a `Ctx`:
  - **Reads** are free (`self()`, `target()`, `within()`, `visible()`, `onCreep()`). These are the same `query.*` functions the browser uses through wasm, so reaction eligibility can be previewed in the browser.
  - **Changes** go only through `Ctx` methods that emit events (`modify()`, `applyStatus()`, `addDice()`, `pushDecision()`, `placeTemplate()`). These are the building blocks. They are **append-only**: never change what one means; add `addDice_v2`, and the versions may share internal code.
  - This keeps the `step`/`apply` contract and the per-player hidden-info filter (T4) sound.
- Data files keep only real data: stats, weapons, points, keywords, slots, display text, and which abilities a unit has (listed by id).
- Ability kinds seen so far: `Passive` (listens to triggers), `Reaction` (window + cost + `eligible` + `resolve`), `Action`.
- Backward compatibility: replays apply stored events (no rule logic is re-run); building blocks are append-only; a replay corpus runs in CI (re-run `step` with the stored seed and compare events).
- Consequence: errata to an *ability* are an engine release (`ENGINE_VERSION`); stats and points follow `data_version`. Two behaviours of one card can't both be selectable unless both functions are kept.
- **Deferred:** the exact code shape of `Ctx` and the ability structs. Discuss later.

Why: readable, checked by the compiler, debuggable, and no effect schema or loader to build. The data-driven approach pays off only when non-programmers write content, and here the lead engineer enters it.

### T1.2: Do the weirdest cards fit? → mostly moot

Any ability can be written as code. The product lead's weirdest cards (PRODUCT B2) become a **stress test for the `Ctx` API** when it's designed.

### T1.3: Content file format → ZON, JSON and TS generated for the browser

Changed from the ★ option (JSON) after discussion.

- One `.zon` file per unit, card, mission and map (e.g. `data/units/terran/marauder.zon`).
- Typed by Zig structs; the struct is the schema. Ids, keywords and statuses are **enum literals**, so `.abilities = .{ .concussive_shells }` only compiles if the ability exists. That replaces a separate data/ability check.
- Comments are allowed, so errata notes go next to the value (`// FAQ 1.3: was 20`).
- `zig build` produces the engine (native + wasm) with the data built in, plus `web/public/data/<data_version>.json` and `web/src/gen/data.d.ts` (TS types made by comptime reflection).
- Start with comptime `@import`. If build times hurt, switch to `std.zon.parse` in a build step or at startup, using the same files and types.
- Accepted costs: ZON is still changing between Zig releases (handled by pinning the Zig version), weaker editor help than JSON plus a schema, and a push towards embedding the data in the binary (confirm at T1.6).

---

## Open: resume here

### T1.4: How does the data get into ZON in the first place? (asked, no answer yet)

The rulebook has no unit cards. Likely a few hundred unit and card files.

- (a) Type it by hand into ZON
- (b) ★ Extract from card PDFs or scans with a one-off script (PDF text extraction or OCR/LLM extraction) into draft `.zon` files, then check and fix each by hand
- (c) A small internal web editor (too much tooling for two people)

Recommendation: (b) if the cards exist as PDFs or decent scans, otherwise (a), one faction at a time. Hand editing in ZON is how changes get made from then on.
**Also asked:** what source do you have for the cards?

### Next in line

- **T1.5** content versioning: changed by T1.1 and T1.3. Rules behaviour follows `ENGINE_VERSION`, stats follow `data_version`. Is one version per build enough?
- **T1.6** embedded vs runtime-loaded: T1.3 leans towards embedded, so one build is one rules + data version. Check this against "old games keep their version" (T2.6 blue/green, or deploy between game nights).
- **T1.7** checking data against the printed cards: ⇄ PRODUCT B7
- Then T2 (rules engine), T3 (geometry), T4 (hidden info), and the rest in questionnaire order. Questions marked ⇄ wait for the product answers.
