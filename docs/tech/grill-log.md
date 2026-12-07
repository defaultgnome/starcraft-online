# Tech grilling log

Running record of the interactive grilling of `docs/tech/questionnaire.md` (one question at a time, `/mattpocock-skills:grill-me`). Decisions here feed `ARCHITECTURE.md` once the session is done. Questions for the product lead go to `docs/product/open-decisions.md`.

**Status (2026-12-07):** resumed. Product answers are in `docs/product/questionnaire.md`. All questionnaire sections answered; `ARCHITECTURE.md` rewritten as v0.2 from this log. Remaining: deferred items below.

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
- Consequence: errata to an ability = a `ctx.before(.vX)` branch in its function (see T1.5, T1.6).
- **Deferred:** the exact code shape of `Ctx` and the ability structs. Discuss later.

Why: readable, checked by the compiler, debuggable, and no effect schema or loader to build. The data-driven approach pays off only when non-programmers write content, and here the lead engineer enters it.

### T1.2: Do the weirdest cards fit? → mostly moot

Any ability can be written as code. The product lead's weirdest cards (PRODUCT B2) become a **stress test for the `Ctx` API** when it's designed.

### T1.3: Content file format → ZON, JSON and TS generated for the browser

Changed from the ★ option (JSON) after discussion.

- One `.zon` file per unit, card, mission and map (e.g. `data/units/terran/marauder.zon`).
- Typed by Zig structs; the struct is the schema. Ids, keywords and statuses are **enum literals**, so `.abilities = .{ .concussive_shells }` only compiles if the ability exists. That replaces a separate data/ability check.
- Comments are allowed, so errata notes go next to the value (`// FAQ 1.3: was 20`).
- `zig build` produces the engine (native + wasm) with the data built in, plus `web/public/data/data-<rules_version>.json` (one per live version, kept forever) and `web/src/gen/data.d.ts` (TS types made by comptime reflection).
- Start with comptime `@import`. If build times hurt, switch to `std.zon.parse` in a build step or at startup, using the same files and types.
- Accepted costs: ZON is still changing between Zig releases (handled by pinning the Zig version), weaker editor help than JSON plus a schema, and data embedded in the binary (confirmed at T1.6: one binary holds every live version).

---

### T1.4: First data entry → extraction script if a source exists, else by hand

- (b) if the cards turn up as PDFs or readable images: a one-off script (not kept in the repo) makes draft `.zon` files, I fix them by hand, and the product lead reviews them (B7).
- (a) otherwise: type by hand, one faction at a time.
- The card source is still unknown; decide when the card info arrives. All later changes (new unit every 2–3 months, B3) are hand edits.

### T1.5: Content versioning → one `rules_version`

- One date-based `rules_version` (e.g. `2026.12.0`) covers engine code and data together. Bump it on any rules change (ability code, stats, points); each release gets a git tag. UI and server-only builds don't bump it.
- Each game stores its `rules_version` and finishes on it (C6). Replays keep the `rules_version` they used.
- Lists store no version; each list is checked against the current `rules_version` when it joins a table.
- Replaces the earlier `ENGINE_VERSION` + `data_version` split (T1.1, T1.3).

### T1.6: Old versions → one engine binary supports every live `rules_version`

Changes the T1.3 consequence "one build = one rules + data version".

- Ability code branches on the game's version (via `Ctx`).
- Data: base ZON plus per-version override ZON, applied by the game's `rules_version`.
- Retiring a version: delete its branches and overrides (fold them into base).
- One server binary and one wasm cover every live version. No per-version workers, and no migration of saved games.
- **T1.6a: base = newest.** Override ZON files pile up one per errata release and walk backwards. To play `2026.04` while base is `2026.06`: apply the `2026.05` override, then `2026.04`, on top of base. Retiring the oldest version = delete its override and its code branches.
- **T1.6b: branches use `ctx.before(.vX)`, keyed on the version that made the change**, and compare by order. `RulesVersion` is an ordered enum (`.v2026_04`, …). `before()` raises `@compileError` when `X <= oldest_supported`. Retiring = move `oldest_supported` up, delete the oldest override, then fix each compile error by deleting the dead side. Ability code never uses `==` on versions.
- **T1.6c: an override replaces the whole file.** `data/overrides/v2026_05/units/terran/marauder.zon` is a full copy using the same struct. To resolve version V: the first file that exists among V's override, then each later override, then base. No `Partial(T)`, no merge code. Comptime builds one resolved table per live version: `data(version)` in the engine, `data-<ver>.json` per live version for the browser.
- **T1.6d: retire a version only when no unfinished game uses it.** A saved game idle for more than 6 months is marked abandoned (finished, no result, replay kept). Check with a SQL query before retiring (by hand, G7). A game on a retired version can't be rebuilt; re-running it under newer rules is not allowed. Keep every `data-<ver>.json` forever so old replays still render.
- **T1.6e: events are append-only**, like the building blocks: add new kinds, or new fields with defaults; never rename, change meaning or remove (`wound_applied_v2` instead). Replays play with the current wasm `apply`. The corpus in `engine/tests/replays/<ver>/` holds real games copied in by hand plus scenario tests. CI: (1) for each live version, re-run `step` and compare events; (2) for every replay, including retired versions, run `apply` to the end with no error.

### T1.7: Checking data against the cards → preview page plus a report link

- `/dev/cards?v=<ver>`: every unit and card for one version, drawn with the same component as the in-game side panel (T6.5). If T1.4 extraction produced source images, show each next to its card. The product lead reviews faction by faction (B7-a).
- A "report a data error" link on every in-game unit card, prefilled with unit id, `rules_version` and field (B7-d). Where it sends to is decided later.
- No unit tests for stats; ability behaviour is covered by scenario tests (T2.5).

### T2.1: Who acts next → a stack of pending decisions

- `Decision` union: `activation`, `reaction_window`, `choice` (carries the engine's `default`), `draft_pick`. The top of the stack = who acts; only their commands are legal.
- A `reaction_window` is pushed only if a reaction passes `eligible()` and is affordable (C4).
- Choices carry the default; the UI pre-selects it, and the player confirms it or picks another (C5).
- Previews run in the browser through wasm `query.*`; nothing reaches the engine before Confirm (C2), so the engine has no tentative state.
- The clock runs for the player on top of the stack (F4). Abilities push with `ctx.pushDecision()`.

### T2.2: Undo and overrides → none

Settled by PRODUCT C1 = a and C2 = a. The engine is final, there are no take-backs after Confirm, and no override command. Rule bugs get reported and fixed in the next `rules_version`.

### T2.3: Event granularity → small events plus a state hash per command

- Small, concrete events (`model_moved`, `dice_rolled{results}`, `wound_applied`, `model_removed`, `decision_pushed`, …), append-only (T1.6e).
- The browser holds the full state (E1: nothing hidden) and applies events with the same wasm `apply`.
- The server sends `hash(state)` with each command's events. On a mismatch the browser fetches the full state and logs a desync bug.

### T2.4: House rulings → `RULINGS.md` with ids, a test per ruling

- `RULINGS.md`: `R-001: <question> → <ruling> (since v2026_12)`. Each ruling has a scenario test named after it and a `// R-001` comment where the code makes the call.
- The product lead reviews by reading `RULINGS.md` (C3 = b).
- Changing a ruling bumps `rules_version` and gets a `ctx.before()` branch.
- Not shown in-game for now; the ids make it cheap to add later.

### T2.5: Engine tests → Zig scenario tests plus one fuzz property test

- Scenario tests are Zig `test` blocks in `engine/tests/` with a small `Scenario` helper (setup ZON + commands). They assert key facts (statuses, decisions, positions, dice counts), not the full event list; the replay corpus (T1.6e) covers full events.
- Sources: rulebook examples, FAQ, rulings (T2.4), B2 weird cards, geometry diagrams (T3.9). Each scenario names its `rules_version`.
- One fuzz test (`zig build test --fuzz`): random legal commands from the top decision → no crash, applying the events equals the `step` state, same seed + commands → same hash.
- Later, if needed: deterministic simulation testing (DST) for server and rooms.

### T2.6: Old engine versions → settled by T1.6

One binary runs every live `rules_version`, so no blue/green or old builds are needed for version reasons. A deploy restart rebuilds rooms from their commands (T5.2).

### T2.7: Dice → one seeded PRNG per game, from Zig std, pinned by a golden test

- One PRNG per game, injected into `step`. Seed from `std.crypto.random` at game start, stored with the game. PRNG state is part of game state and its hash.
- Use Zig std, naming the algorithm explicitly (e.g. `std.Random.Xoshiro256`, not `DefaultPrng`).
- A golden test: fixed seed → the first N results of our own `rollD6()` (covers both the generator and std's range reduction). If a Zig upgrade breaks it, copy the old std code into the engine.
- Previews never draw from it (they show dice counts, not results).

### T3.1: Moving a multi-model unit → drag the leader, formation follows, auto-fix, adjust

- Drag the Leading Model; the other models keep their offsets and move with it.
- Followers in illegal spots get moved to the nearest legal spot by auto-coherency (T3.8) as the engine default (C5).
- Any model can be dragged to adjust it before Confirm. Models of the same unit pass through each other; other units are obstacles (D1).
- Confirm sends one `move` command with every model's final position. The engine checks all of them; the browser runs the same wasm checks while dragging (illegal = red). No settings toggle.
- **Correction (rulebook §4, found at T3.5):** only the Leading Model *moves* (path + distance). The other models are *set* in coherency: Wholly Within 3" of the leader with a legal Coherency Link, ignoring obstacles on the way. Followers are checked for legal position + link only, never for path.

### T3.2: Placement precision → free, `i32` in 1/100 inch, no floats in rules

- Free placement, no grid. Positions are `i32` in 1/100 inch; distances are compared squared in `i64`; no `sqrt` or floats in rules code (native and wasm must match bit for bit).
- Dropping the Leading Model outside its reachable area clamps it to the nearest reachable point.
- The browser draws with floats and converts to integers before calling the engine.

### T3.3: Move-range highlight → exact for the leader, outline per follower

- Leading Model: the exact legal end-area, from the same wasm function the engine uses (shaded = legal; makes the T3.2 clamp trustworthy).
- Followers: a green or red outline per model from the engine's per-model check; no area.
- Computed once when the drag starts, not every frame.

### T3.4: Shapes → circle bases, convex terrain polygons

- Rulebook and FAQ don't define base shapes (they're on the unit cards). `Base = union(enum) { circle: struct { r: i32 } }`; add `.oval` only when a card needs it.
- Terrain = convex polygons with integer vertices in 1/100 inch; L-shapes become several pieces (the FAQ already treats long walls as several). A load check rejects concave pieces.
- Mission markers (32mm) and round tokens are circles.

### T3.5: Terrain piece in the map file

```zig
const Terrain = struct {
    footprint: []const Point,          // convex, 1/100"
    size: u8,
    kind: enum { wall, platform, ramp, grass }, // wall = vertical; platform = walkable surface
    on: ?TerrainId = null,             // stacked: Effective Size += parent's
    access_points: []const Segment = &.{}, // where elevation changes
    art: ?Art = null,                  // drawing only
};
```

- Elevation follows from the surface stood on: platform Size 1–2 = MID GROUND, 3+ = HIGH GROUND; a ramp = Size 1 mid ground, entered only via its two access points.
- IMPASSABLE is derived: a platform with no access points.
- Grass removal is game state (`removed_terrain`), not map data.
- No special-rules field until a map needs one. Doorways = space between two convex pieces.

### T3.6: Line of sight → exact blocker filter, sampled lines

- Step 1 (exact): per piece, decide whether it blocks this pair (Full Cover, Direct Cover, Flying, Close Quarters; Elevation Dead Zone as its own check). Integer size comparisons and squared distances only.
- Step 2 (sampled): points every ~0.25" around each base edge from a comptime integer offset table per radius; visible if any A→B segment avoids every blocker (exact integer segment-vs-convex-polygon test). Test centre-to-centre first, stop at the first clear segment.
- `ponytail:` ceiling: can miss gaps thinner than ~0.25". Upgrade: smaller spacing, or exact tangents with rationals if a ruling ever needs it.

### T3.7: Paths and reachable area → inflated visibility graph, integer lengths

- Rules (§4.6, §8.5.3, §8.7.7): measure the Leading Model's actual path ≤ Speed (Charge: Speed + D6). Blocked by enemy models, other friendly units, terrain Size ≥ 2 (not grass). Gap clearance by Size: ≤ 2 → 1", 3+ → 3". Elevation changes only at access points. Grass the path crosses is destroyed. Flying moves point to point.
- Engine: a visibility graph per elevation layer; obstacles grown by clearance/2 as integer convex polygons with flat-cut corners; access points link layers; Dijkstra; leg length = integer `isqrt` (floor).
- Command = endpoint + optional waypoints (shift-click, e.g. to route around grass). Default = shortest path. The engine checks each leg and sums.
- Browser highlight: Dijkstra from the start once per drag, then shade a 0.25" grid (display only); drop and Confirm use the exact engine query.
- `ponytail:` ceilings: corner paths up to ~4% longer than true arcs; shading accurate to 0.25". Upgrade: more offset vertices.

### T3.8: Auto-coherency → one shared `placeFollowers()`, greedy with 3 orders

- Rules (§4.4, §8.5.3): followers Wholly Within 3" of the leader, with a legal Coherency Link, no overlap, not Within 1" of an enemy (for a Charge: of a non-target). A model with no legal position is removed as a casualty.
- One function, shared by the browser helper and the engine: closest-to-leader first; target spot = old position + leader's move; exhaustive ring search (0.25" steps out to 3", fixed integer angle table); first legal spot with a link wins.
- If any model is left without a spot, retry in 2 other orders (farthest first, reverse).
- Casualty: the command marks a model `no_legal_position`; the engine accepts it only if `placeFollowers()` with the player's other positions also finds nothing.
- **R-001** (goes into `RULINGS.md`): "no legal position" is judged per model, given the other models' current positions, not by a search over all combinations.

### T3.9: Geometry milestone gate → tests + demo page + perf check

1. Every rulebook geometry diagram (~20 "In this example": LoS, cover, dead zone, close quarters, coherency, gaps, engagement, Wholly Within) becomes a passing scenario test.
2. The §15 wasm demo page (one map, drag a unit, move shading, auto-coherency, LoS toggle, ruler): the lead engineer and the product lead each try it for 10 minutes and find nothing wrong.
3. Shading and LoS toggle under ~50ms in the browser for a 10-model unit; otherwise optimise T3.6/T3.7 first.

All three pass before game-loop work starts.

### T4.1: Hidden info → one narrow per-player `view()`

- The rulebook's Closed Lists hide only the undeployed roster (units + upgrades). A unit is fully revealed when set on the battlefield; Tactical and Faction Cards are always public. Nothing else is ever secret (E1).
- `view(state, player)` replaces the opponent's undeployed units with a count and redacts events that would leak them; `unit_deployed` carries the full unit. Open Lists: view = full state.
- The state hash (T2.3) = hash of the player's view. Spectators get a view with both rosters hidden. Replays show everything after the game ends.
- The `view()` seam goes in from the start (identity function); the redaction lands late, before matchmaking (A5 cut order).

### T4.2: Browser queries on a partial view → settled by T4.1

Queries run on the player's view. A player's own previews need only their own units and public state. Whether the opponent's undeployed units can react is decided on the server only (it pushes the `reaction_window`).

### T4.4: Spectators → settled by T4.1 + E4

Spectators get the public view (both undeployed rosters hidden under Closed Lists).

### T4.3: Verifiable dice → no, trust the server

- No commit/reveal, no verify button.
- The seed and PRNG state never leave the server: `view()` always strips them, so the per-view hash (T2.3) excludes them. Otherwise a browser could predict rolls.

### T5.1: Clock → server room owns it, time stays out of the engine

- The room enforces the clock with the injected clock; the browser only displays it. It runs for the player on top of the decision stack (incl. reaction windows).
- Each `game_commands` row stores a server timestamp, so the clock is recalculated on rebuild (T5.2).
- After the main clock runs out: 30s per decision (F5). When that runs out, the room logs a `timeout` command; the engine resolves it deterministically (activation → Hold, reaction → decline, choice → default, draft → first option).
- Default lengths per scale are open with product (`docs/product/open-decisions.md` #1, #2); placeholder 45 / 90 min.

### T5.2: Coming back → rebuild from commands; saves resume as child games

- Restart or idle: rebuild the room from `game_commands` on reconnect; unload rooms idle > 30 min.
- Disconnect (F6): the room runs the 3/5/8 min timer, then offers the opponent "claim win / keep waiting". Room logic only.
- Save (F7): the game becomes `saved`. Resume = a new game row with `parent_game_id` + `parent_seq`, same `rules_version` and locked lists; rebuilt by re-running the parent's commands up to `parent_seq`, then its own. No snapshot format. The PRNG continues. A new player takes over a side.
- The parent replay ends at the save; the child's links back to it. A resumed game is always unranked.
- What saving does to the ranked original is open with product (`docs/product/open-decisions.md` #4).

### T5.3: Push to the browser → one WebSocket per tab, with channels

- `/ws`, one per tab; messages carry a channel (`lobby`, `game:<id>`, `chat:<id>`); a tab subscribes when it opens a game.
- One auth path, one reconnect; on reconnect each channel resyncs with "everything after seq N".

### T8.1 (pulled forward): Server language → Zig

- The server is Zig and calls the native engine directly (one binary). The TS server running `engine.wasm` was weighed and rejected.
- Accepted costs: OAuth, email, sessions and WS resync written with young libraries; std churn on Zig bumps.
- Way back if server work drags: the engine API (commands in, events out, JSON) doesn't depend on the server language.

### T5.4: HTTP/WS library → http.zig + websocket.zig, behind a thin wrapper

- Both target Zig 0.17.0 on `master` (`zig-X.YY` branches for older versions). Pinned by commit hash in `build.zig.zon`.
- `server/src/http.zig` wraps them so room and engine code never import them; a swap touches one file.
- First server milestone (auth + one WS room) doubles as the spike; fallback = std `http.Server` + own WS framing.
- Caddy in front: TLS and static files (SPA, `data-<ver>.json`, `engine.wasm`).

### T5.5: Zig version → 0.17.1, pinned in `build.zig.zon`

- `.minimum_zig_version = "0.17.1"`; CI installs the same version. No mise or `.tool-versions`.
- Upgrades go on a dedicated branch, only once http.zig/websocket.zig `master` support the new version. Merge when the dice golden test (T2.7), both replay corpus checks (T1.6e), ZON parsing and all scenario tests pass. Never in the week a unit drop ships. No tracking of dev builds.

### T6.1: Devices → everything on every device, mobile included

- Desktop, tablet and phone, game screen included. "Mobile is really important."
- UI handoff (`docs/design/ui-handoff/`): mobile designs exist for sign-in, lobby, open table, profile, settings; **no mobile game screen yet**.
- **T6.1a: touch first, mouse and keyboard as shortcuts.** All input via Pointer Events; nothing hover-only or keyboard-only (every key = a visible button; waypoints via an "add waypoint" button, shift-click on desktop); drag offset + zoom lens for precise placement. Same Solid app with responsive layout; phone side panels = bottom sheets. The T3.9 perf gate (50ms) is measured on a mid-range phone. The mobile game screen needs a design pass before game-screen work (geometry milestone doesn't wait). The first playtest (A1) is still desktop.
- Styling must use the handoff's CSS variables; theme = root class (`sc terran|protoss|zerg`) swapping variables. `dark:`/`light:`-style variants only for real exceptions.
- **T6.1b: Tailwind v4 + the handoff CSS.** Tailwind is build-time only (only used classes are emitted, no runtime cost); the cost is repo setup (`@tailwindcss/vite`). `theme.css` + `mob.css` stay the source of truth: the ~150 component classes are imported into `@layer components` unchanged (not rewritten as utilities). Tokens are mapped with `@theme inline { --color-bg0: var(--bg0); … }` so utilities resolve the variables at runtime and the root-class theme swap (`sc terran|protoss|zerg`) keeps working. Utilities are for layout and spacing. Keep it clean: colours only via the theme tokens (a CI grep fails on hex/rgb outside `theme.css`), no arbitrary values like `bg-[#123]`, no `dark:`-style variants except real exceptions.

### T6.2–T6.4, T6.6, T6.8–T6.11: Screen behaviour → engineering defaults, product reviews

These are product/design calls. Build the simplest version that fits the product answers; the product lead reviews them in `docs/product/open-decisions.md` #5:
- T6.2 activation: tap unit → action bar (wasm `legalActions()`) → preview → Confirm/Cancel → animated result → opponent prompt with default.
- T6.3 confirm: explicit Confirm (Enter), nothing sent before (C2).
- T6.4 dice: quick animation, tap to skip, instant setting.
- T6.6 tools: the design's five (Ruler, LoS, Grid, Effect bubbles, Starting zone of influence), always shown.
- T6.8 keys: design keys (Tab/S/G/E/Z) + Enter/Esc/Space/Q-E; each key also a button (T6.1a).
- T6.9 replays: play/pause, step ±1 action, jump to round, speed; no viewpoint switch.
- T6.10 board art: flat top-down bases with icon + name, textured terrain polygons, ramps drawn.
- T6.11 background tab: title + favicon change, optional sound.

### T6.5: Side panels → DOM; canvas only for the board

Rule: on the map = canvas; everything else (side panels, match bar, action bar, prompts, dice tray, chat) = DOM (Solid + Tailwind/theme classes). Phone: panels become bottom sheets.

### T6.7: Pan and zoom → one gesture map via Pointer Events

- Zoom: pinch (touch) / wheel around cursor (mouse). Pan: two-finger drag or one finger on empty board / drag empty board or middle button. One finger/left button on a unit = select/move. Fit-table button (+ `F`).
- Drag start decides: on a unit = move, on empty board = pan; no mode switch.
- Zoom from whole table up to ~1" = 120px. No mini-map. The camera is local UI state, never sent or replayed.

### T7.1: Game logs → `game_commands` rows forever, with a written cost-cut plan

- `game_commands(game_id, seq, ts, command_json, events_json)`. Rebuild reads commands, replays read events, child games read the parent's rows up to `parent_seq`. The site doc's ".json file" = `GET /games/:id/export.json`, built on request.
- Size: ~300 KB per game; 1,000 games ≈ 300 MB.
- All replay reads go through one `loadReplay(game_id)` function so storage can change behind it.
- **Cost-cut plan** (do steps only when needed; trigger e.g. DB > 5 GB or disk cost noticeable):
  1. Finished games: zstd-compress commands + events into one `game_archive(game_id, blob)` row, delete their `game_commands` rows (~10× smaller). Unfinished and saved games stay as rows.
  2. Move archive blobs to object storage (S3/R2-class); the DB keeps a key. Browsers fetch replays from the bucket/CDN directly.
  3. Optional: drop `command_json` from archives of retired versions (they can't be re-run anyway, T1.6d); keep events.

### T7.2: Email and accounts

- Password accounts: email required and unique; a verification link is sent but doesn't block play (needed only before a reset link goes to that address).
- Discord accounts: no email; OAuth scope `identify` only.
- "Connect Discord" in settings links Discord to an existing password account. No merging of two existing accounts (by hand in the DB, G7).
- `users(id, username unique, email null unique, email_verified_at, password_hash null, discord_id null unique, …)`; each account has a password or a Discord id.

### T7.3: Sending email → transactional API, one function

A free-tier transactional API (Resend / Postmark / SES, picked when the domain is bought), one HTTPS POST via `std.http.Client` behind `sendEmail(to, template, vars)`. SPF/DKIM on our domain. Reset requests rate-limited per address and per IP.

### T7.4: Password hash and sessions

- Argon2id from Zig std (`std.crypto.pwhash.argon2`), OWASP baseline m = 19 MiB, t = 2, p = 1, stored as PHC string; rehash at login if settings are raised.
- At most ~4 concurrent hashes (memory on a small VM); login rate-limited per IP and per account.
- Sessions: random 32-byte token in an `HttpOnly; Secure; SameSite=Lax` cookie; DB stores only sha256 in `sessions(token_hash, user_id, expires_at)`; WebSocket checks the same cookie; 30-day sliding expiry.

### T7.5: Account deletion → soft delete in one transaction

- Wiped: email, password hash, Discord id, sessions, lists, settings, avatar choice, achievement progress.
- Kept: the `users` row with `deleted_at`, and the username on finished games and replays (G6 = b). Profile shows "Deleted account"; its replay list is hidden. The username stays reserved forever.
- Unfinished and saved games are conceded as losses. Chat text becomes "[deleted]". Opponents' records don't change.

### T8.2: Boundary format → JSON via `std.json`, TS types generated

- The server calls the engine natively (no serialisation). JSON only at browser↔wasm, server↔browser (WS) and DB rows, generated by `std.json` from the same Zig structs.
- TS types for commands, events and `Decision` generated by comptime reflection into `web/src/gen/engine.d.ts` (like `data.d.ts`).
- wasm calls: JSON in wasm memory, one `alloc`/`free` pair, one entry point per call. Binary only if profiling says so.

### T8.3: Deploys → plain restart at any time, no blue/green

- Deploy = `systemctl restart`. Rooms rebuild from `game_commands`; clients show "Reconnecting…" and resync by seq.
- On SIGTERM each loaded room logs a room-level `clock_pause` row, and `clock_resume` on rebuild (engine ignores them), so downtime isn't charged to the player on top. A crash still counts the gap (accepted).
- New `rules_version` releases deploy the same way; running games keep their version.

### T8.4: Hosting → host machine + Tailscale until the playtest is stable, then a VM

- Playtest phase: one tester's machine runs the server; in dev mode the Zig server serves the SPA, `engine.wasm` and data JSON itself (no Caddy); SQLite is a local file. `tailscale serve` gives an HTTPS `*.ts.net` URL; other testers join the tailnet and open it in a browser. Discord redirect URIs: the tailnet URL + `http://localhost:…`. `sendEmail()` prints links to the log. Limits: game runs only while the host is on; testers install Tailscale.
- After the playtest is stable: one small VM (~$5–10/mo), a domain, Caddy (TLS + static), nightly `sqlite3 .backup` to object storage (14 days). CI builds, `scp` + `systemctl restart`. Moving = copy binary + SQLite file.
- Auth in-house (Discord OAuth ≈ 100 lines via `std.http.Client`, plus password/email/sessions per T7.2–T7.4). No Clerk: JS-first SDKs, RS256 JWT verification has no public Zig std API, split user data, per-user billing.

### T8.5: Frontend → Solid, TanStack Query for HTTP data

- Solid stays (fine-grained updates for clock/events/drag, small bundle for phones). Solid Router.
- `@tanstack/solid-query` for all HTTP data around the game (profile, lists, history, replay lists, settings, lobby tables). Game state stays in Solid stores fed by the WebSocket; WS `lobby` messages invalidate matching queries (e.g. game finished → history). Other TanStack libraries only when a real need shows up.

### T8.6: Build plan → step 0 skeleton, then two parallel pillars

- **Step 0 (one short branch):** monorepo `engine/ server/ web/ data/`; one `zig build` → engine lib, server binary, wasm, generated TS; Vite web; CI. Real types for `Command`, `Event`, `Decision`, `GameView`; `newGame/step/apply/view/legalActions` stubbed; `engine.d.ts` + `data.d.ts` generated. One hand-written fixture `GameView` JSON (2 units, 1 map). One draft faction ZON. WS envelope `{channel, seq, type, payload}`. Empty Solid app with Tailwind + `theme.css`.
- **Pillar A, shell:** web shell (theme, components, sign-in, lobby, open tables, profile, settings, list builder) + server ordinary parts (SQLite + migrations, auth, sessions, Discord, users, lists CRUD, tables, `/ws` hub with the `lobby` channel) + the DOM half of the game screen against the fixture. List legality = `engine/src/lists.zig` (first real engine function, or a stub that accepts everything at first).
- **Pillar B, game:** engine geometry → T3.9 gate (tests + demo page + phone perf) → game loop (`Ctx`, decision stack, versions, `view()` seam) → canvas board → game room on `game:<id>` (`game_commands`, clock).
- **Merge** when B's room is real: swap the fixture for the live channel → playtest over Tailscale (T8.4).
- B is the long pole and sets the playtest date; A's spare time → data entry (T1.4) → mobile layouts.
- After the playtest, in A5 cut order: mobile game screen → matchmaking + ratings → helper polish → Closed Lists redaction → icons → achievements → replays UI → VM + domain before wider invites.
- Faction scope for the playtest: `docs/product/open-decisions.md` #6.

### T8.7: CI → GitHub Actions, every push and PR, Zig 0.17.1

1. Engine `zig build test` (scenarios, rulings, dice golden test, diagram tests).
2. Fuzz property test, bounded (~60s).
3. Replay corpus checks 1 and 2.
4. Data: comptime ZON typing + convex-terrain load check.
5. Builds: server, `engine.wasm`, generated `engine.d.ts`/`data.d.ts` + a diff check that they're committed and current.
6. Server `zig build test`.
7. Web `tsc --noEmit` + `vite build` + stray-colour grep.

Not in CI: phone perf gate (manual at T3.9), deploys (manual until the VM).

---

## Deferred (decide when the work starts)

- Exact code shape of `Ctx` and the ability structs (T1.1); stress-test with PRODUCT B2 cards.
- List legality rules in `engine/src/lists.zig` (from the rulebook army-building part).
- After the playtest: matchmaking algorithm, rating system (F9-d), achievements computed from events (ranked only, G3), chat report/mute storage (F10).
- Product answers pending in `docs/product/open-decisions.md` (#1–#6).
