# ARCHITECTURE.md — StarCraft TMG Online

Status: **agreed baseline, v0.2** (2026-12-07). Change this file when a decision changes.

- Why each decision was made (and what was rejected): [`docs/adr/`](docs/adr/). What the product must do, with ids (A1, C2, …) cited below: [`docs/product/PRODUCT.md`](docs/product/PRODUCT.md).
- Game rules: [`docs/rules/`](docs/rules/).
- Whiteboard: https://claude.ai/artifact/HLvkM8Nuk4ob61RfHH9Yj2
- UI design: `docs/design/ui-handoff/` (`DESIGN.md`, `theme.css`, screens).

---

## 1. What we are building

A web app where players build army lists and play full games of *StarCraft: Tabletop Miniature Game* against each other, with a complete rules engine enforcing every rule. Nothing to install. **Desktop, tablet and phone, game included.**

Feature scope (from the pitch, [`docs/product/PITCH.md`](docs/product/PITCH.md)): accounts (password + email, or Discord), player icons and achievements, list builder with legality checks, matchmaking and open tables, the full game (map, deployment, missions, 5 rounds × 4 phases, alternating activation), save and resume, replays, chat, and helpers (move-range highlight, auto-coherency, LoS toggle, dice-count preview, ruler).

Product answers that shape the engine:
- **The engine is final:** no undo, no overrides, no take-backs after Confirm (C1, C2). Rule bugs are fixed in the next rules version.
- **Nothing is hidden** except the undeployed roster under Closed Lists, which is a table option (E1, E2).
- **Content changes often:** a new unit every 2–3 months and FAQ/points twice a year, followed within days (B3, B4). **A game finishes under the rules it started with** (C6), including saved games resumed weeks later (F7).
- Optional reactions are offered only when one is possible and affordable (C4). Choices come with an engine default that the player confirms or changes (C5); the Colour is pre-selected for no one, its default applying only on timeout.

## 2. Principles

1. **Lean and handmade.** Few moving parts, written by us, understood by us. No framework or service unless it removes real work we don't want to own (TLS is the canonical example).
2. **One server first.** One process, one binary. A dev machine over Tailscale for playtests, then one small VM.
3. **Seams now, splits later.** The code is one process but cut along the lines where it would later split into separate servers.
4. **The rules engine is the product.** Written once in Zig, built native (server) and wasm (browser).
5. **The server is authoritative.** The browser previews; the server decides and rolls the dice.
6. **Determinism everywhere in rules.** Integer maths, a seeded PRNG, append-only events. Native and wasm agree bit for bit.
7. **Cheap.** Free until the playtest is stable; then ≈ €6–10 a month plus a domain.

## 3. System overview

```
Browser (desktop / tablet / phone)       Host: dev machine (playtest) → one VM (later)
┌──────────────────────────┐        ┌──────────────────────────────────────────────┐
│ Solid SPA (TS)           │ HTTPS  │ Caddy (VM only: TLS + static files)          │
│  TanStack Query (HTTP)   │ ─────▶ │   │      playtest: `tailscale serve` instead │
│  Solid stores (WS)       │  WSS   │   ▼                                          │
│ Canvas 2D board          │        │ zig server (one process, one binary)         │
│ engine.wasm              │        │  ├─ http    API, /ws hub, static (dev mode)  │
│  (queries, apply,        │        │  ├─ auth    sessions, password, Discord      │
│   previews)              │        │  ├─ lists   CRUD + legality (engine)         │
└──────────────────────────┘        │  ├─ lobby   tables, matchmaker, chat         │
                                    │  ├─ rooms   live games, in memory            │
                                    │  │           └─ engine (native, all live     │
                                    │  │              rules versions)              │
                                    │  └─ store   the only module touching SQL     │
                                    │        ▼                                     │
                                    │  SQLite (WAL) ── nightly .backup ─▶ object storage
                                    └──────────────────────────────────────────────┘
```

## 4. Tech stack

| Layer | Choice | Why |
|---|---|---|
| Rules engine | Zig, no I/O, built native + `wasm32-freestanding` | One implementation of the rules for server and browser |
| Zig version | **0.17.1**, pinned in `build.zig.zon` and CI | Pre-1.0; upgrades are deliberate (§14) |
| Server | Zig, single static binary, calls the engine natively | One language, one binary. A TS server running `engine.wasm` was weighed and rejected ([ADR-0016](docs/adr/0016-server-in-zig.md)) |
| HTTP / WebSocket | `http.zig` + `websocket.zig`, pinned by commit, behind `server/src/http.zig` | Both track Zig 0.17; a swap touches one file. Fallback: std `http.Server` + own WS framing |
| Auth | In-house: Argon2id (std), DB sessions, Discord OAuth (~100 lines via `std.http.Client`) | No Clerk: JS-first SDKs, no public Zig std RSA verify, split user data, per-user billing |
| Email | Free-tier transactional API (Resend / Postmark / SES), behind `sendEmail()` | Only verification and reset links. Dev mode prints links to the log |
| Database | SQLite (WAL): amalgamation package, translated with `addTranslateC` (`@cImport` is gone in 0.17) | No DB server; plenty for this scale |
| Backups | Nightly `sqlite3 .backup` to object storage, 14 days | Litestream later if a day of loss ever matters |
| TLS, static files | Caddy (VM only) | Automatic certificates. On the playtest host, `tailscale serve` gives HTTPS and the Zig server serves static files |
| Frontend | Solid + Vite + Solid Router, TypeScript, static build | Fine-grained updates (clock, events, drag), small bundle for phones |
| HTTP data in the browser | `@tanstack/solid-query` | Caching and invalidation for profile, lists, history, tables, settings |
| Styling | Tailwind v4 + the handoff's `theme.css` / `mob.css` | Build-time only. Component classes kept as they are; tokens mapped to the theme variables (§9) |
| Board rendering | Canvas 2D, hand-written | Bases, terrain, templates, overlays. WebGL only if profiling demands it |
| CI | GitHub Actions | §14 |

**Not used, on purpose:** SSR (SolidStart etc.), React, Clerk or other hosted auth, Kubernetes, Docker in production (a systemd unit runs one binary), Redis, a message broker, Postgres (until §15 says so), serverless platforms, blue/green deploys (§13).

## 5. Repository layout

```
/engine            Zig. Pure rules engine. No sockets, files, clock or global RNG.
  /src
    root.zig                  the public interface; tests reach the engine through it
    GameScenario.zig          test-only scenario builder (exported in test builds only)
    state.zig exec.zig step.zig apply.zig   State, the Exec write surface, step/apply
    game.zig                  the Game: setup, then step/apply
    setup.zig setup_build.zig setup_check.zig   building and checking a game's setup
    (content data types come from /data via data.zig)
    decision.zig resolution.zig decision_stack.zig   a Decision and its Resolution, paired by one module
    compact.zig               bounds the memory a long game retains
    abilities/                one function per ability (§6.3)
      ctx.zig aim.zig         Ctx (no Exec reachable), shared targeting checks
      fixture.zig             test-only ability fixtures
      protoss/ terran/ zerg/  ability files by Unit, plus faction_cards, tactical_cards,
                              shared helpers and mechanics (creep, arrival, who_acts)
    flow/                     draft, phases, scoring, timeout
      activation.zig          the Unit Turn machine
      activation_order.zig activation_command.zig activation_resolution.zig
    query.zig query/          read-only questions; query/eligibility.zig = who may act
    rules/                    question.zig (vocabulary), ask.zig (dispatch), tally.zig (arithmetic),
                              loadout.zig, characteristics.zig
    attack/ actions/ geometry/ missions/   rules by topic
    lists.zig                 list legality
  /tests           scenario tests, rulings tests, replays/<ver>/ corpus
/server            Zig. The single server binary. Depends on /engine.
  /src
    main.zig       wiring only: build implementations, inject them, start
    http.zig       the only file importing http.zig / websocket.zig
    auth/ games/ lists/ lobby/ profiles/ rooms/ store/ notify/
    routes.zig     the route table
/web               Solid + Vite + TS
  /src/gen         engine.d.ts, data.d.ts (generated, committed, checked in CI)
  /src/engine      wasm loader; engine.wasm is a Vite asset from zig-out/bin (not committed)
  /src/maps        map builder: ZON read/write, editor core, page, preview
  /vite            dev-only Vite plugins (not shipped)
  /public/data     data-<rules_version>.json (generated, one per version, kept forever)
/data              ZON content: units/, cards/, missions/, maps/ (base = newest version)
  /overrides/<ver>/ whole-file copies for older rules versions (§6.2)
/migrations        migrations.zig, 0001_init.sql, … (embedded into the server binary)
/tools/gen         Zig generator: engine.d.ts, data.d.ts and the per-version data JSON
/scripts           check.sh (every gate; CI runs the same), hooks/pre-commit
RULINGS.md         house rulings R-001… (§6.6)
```

One `zig build` produces the engine lib, the server binary, `engine.wasm`, the generated TS types and the per-version data JSON.

## 6. Rules engine

Pure Zig, no I/O, caller-provided allocator.

### 6.1 Content data

- **ZON, one file per unit, card, mission and map** (`data/units/terran/marauder.zon`), typed by Zig structs. The struct is the schema. Ids, keywords and statuses are enum literals, so `.abilities = .{ .concussive_shells }` compiles only if that ability exists. Comments hold errata notes.
- Data holds stats, weapons, points, keywords, slots, display text, and which abilities a unit has (by id). **Ability behaviour is code** (§6.3).
- Embedded at build time with comptime `@import`; switch to `std.zon.parse` in a build step if build times hurt.
- The browser gets `data-<ver>.json` per live version plus generated `data.d.ts`.
- First entry: a one-off extraction script into draft ZON if the cards exist as PDFs or images, otherwise by hand, one faction at a time. The product lead checks the data on a `/dev/cards?v=<ver>` preview page that uses the in-game card component, and players report errors with a link on every in-game card.

### 6.2 Rules versions

- **One date-based `rules_version`** (e.g. `2026.12.0`) covers engine code and data together. Bump it on any rules change (ability code, stats, points, rulings); each release gets a git tag. UI and server-only builds don't bump it.
- Every game stores its `rules_version` and finishes on it. Lists store no version and are checked against the current one when they join a table.
- **One binary supports every live version** (server native and browser wasm alike). There are no per-version workers and no migrations of saved games.
- **Data:** base = newest version. Older versions are whole-file copies in `data/overrides/<ver>/`. Version V resolves each file as: V's override, else the next newer override, …, else base. Comptime builds one resolved table per live version: `data(version)`.
- **Code:** ability errata branch on the version that made the change:
  ```zig
  if (ctx.before(.v2026_06)) { range = 6; } else { range = 8; } // FAQ 2026.06
  ```
  `RulesVersion` is an ordered enum. `ctx.before(X)` is a `@compileError` once `X <= oldest_supported`, so retiring a version lists every dead branch. Ability code never uses `==` on versions.
- **Retiring a version:** only when no unfinished game uses it (one SQL query, by hand). Saved games idle more than 6 months become abandoned (finished, no result, replay kept). Retiring = raise `oldest_supported`, delete the oldest override folder, delete each dead branch the compiler names. Keep every `data-<ver>.json` forever so old replays render.

### 6.3 Abilities: Zig functions on a `Ctx` API

- One function per ability in `engine/src/abilities/<faction>/<content>.zig`, registered under an `AbilityId` enum, so a missing implementation is a compile error.
- Ability code never gets `*Game`, only a `Ctx`:
  - **Reads** are free, through the `Reader` on the `Ctx` (`unit()`, `owner()`, `unitWithin()`, `unitVisible()`, `onCreep()` and so on). These are the same `query.*` functions the browser uses.
  - **Changes** go only through event-emitting `Ctx` methods (`addEffect`, `addStatus`, `addAttackDice`, `place`, `summon`, `choose`, and the rest in `engine/src/abilities/ctx.zig`). They are **append-only**: never change what one means; add a new method instead.
- **Ability file rule:** ability files cannot reach `Exec`. There is one refusal channel, `ctx.refuse`. Targeting checks that several abilities share live in `abilities/aim.zig`. An ability that asks a player something needs a continuation (what to do with the answer).
- Ability kinds (`Ability.Kind`): `.active` (`check` + `resolve`), `.passive` (`answer` and `on`, listening to triggers) and `.reaction` (`triggers` + `eligible` + `resolve`). An ability not written yet is `Ability.todo(kind)`, which is refused when used and never offered; `Ability.sizedBy` makes one `todo` until the data gives its tokens a size (#22).
- The shape of `Ctx` is in `engine/src/abilities/ctx.zig`. The product lead's weirdest cards (Concussive Shells, Admiral of the Infested, Coordinated Strike) are its stress tests.

### 6.4 API shape

```
newGame(setup, rules_version, seed) -> State and opening events
step(state, player, command) -> events or Rejection      // server only; validates, rolls dice
apply(state, event) -> State                              // server and browser; pure
view(state, player) -> GameView                           // per-player redaction (§6.8)
query.*(view, …)                                          // browser and server; read-only
   legalActions(unit), moveReach(unit), visibleModels(a, b),
   validTargets(unit, weapon) with dice counts, placeFollowers(unit, leader_pos), …
lists.validate(list, rules_version, table_settings)
```

- `step` runs only on the server. The browser sends commands and gets events with concrete results (dice, removed models, final positions).
- **Who acts next is a stack of pending decisions:** `activation`, `reaction_window`, `choice` (carries the engine's `default`; pre-selected except for Colour, whose default applies only on timeout), `draft_pick`. The top names the acting player; only their commands are legal. A `reaction_window` is pushed only if some reaction passes `eligible()` and is affordable. Abilities push with `ctx.choose()` (or `ctx.askInput()`).
- Previews run in the browser; nothing reaches the engine before Confirm, so the engine has no tentative state.
- **Events are small and concrete** (`model_moved`, `dice_rolled{results}`, `wound_applied`, `model_removed`, `decision_pushed`, …) and **append-only**: new kinds or new fields with defaults; never rename, remove or change meaning (`wound_applied_v2`). Replays play with the current wasm `apply`.
- The server sends `hash(view)` with each command's events. On a mismatch the browser re-fetches its view and logs a desync bug.

### 6.5 Dice

- One PRNG per game, from Zig std with the algorithm named explicitly (e.g. `std.Random.Xoshiro256`); `step` draws from `state.prng`, and no rng is passed in. Seed from `std.crypto.random`, stored with the game (a resumed game goes on with its parent's). PRNG state is part of the state, not of the view or its hash.
- A golden test pins the first N results of our `rollD6()`. If a Zig upgrade breaks it, the old std code gets copied into the engine.
- **The seed and PRNG state never leave the server while the game is in progress** (`view()` strips them, and `export.json` refuses an unfinished game). A finished game may expose its seed: there is nothing left to predict, and it makes replays verifiable. This is safe because every new game's seed comes from `std.crypto.random` and is never derived from another; the one reuse is a resumed game, so a game with a parent or a child is exported without its seed ([ADR-0029](docs/adr/0029-seed-exported-after-game-ends.md)). No commit/reveal: players trust the server. The stored seed is 32 bytes; the engine's seed is its first 8, little-endian.

### 6.6 Rulings

`RULINGS.md` lists house rulings as `R-001: <question> → <ruling> (since v2026_12)`. The engineer decides (simplest reading), the product lead reviews. Each ruling has a scenario test named after it and a `// R-001` comment where the code makes the call. Changing a ruling bumps `rules_version`.

### 6.7 Geometry

All rules geometry is integer: positions `i32` in 1/100 inch, distances compared squared in `i64`, no floats or `sqrt` in rules decisions (path lengths use integer `isqrt`, floor). The browser draws with floats and converts before calling the engine.

- **Shapes:** a base is a union of at most two capsules (every point within a radius of a spine segment): round (spine of length 0), `.oval` (a stadium, the Hydralisk's 100 x 40 mm) or `.cross` (two crossed pills, the Raven's 100 x 2 mm). `Base = union(enum) { circle, oval, cross }`, set from the card's `base_shape` by `base_size.baseOf`; a test in `base_size.zig` keeps every non-round base's reach within a Blast Template's radius. Terrain is **convex polygons** only; L-shapes are several pieces; a load check rejects concave pieces.
- **Terrain piece:**
  ```zig
  const Terrain = struct {
      footprint: []const Point,               // convex, 1/100"
      size: u8,
      kind: enum { wall, platform, ramp, grass },
      on: ?TerrainId = null,                  // stacked: Effective Size += parent's
      access_points: []const Segment = &.{},  // where elevation changes
      art: ?Art = null,                       // drawing only
  };
  ```
  Platform Size 1–2 = MID GROUND, 3+ = HIGH GROUND. IMPASSABLE is derived (a platform with no access points). Grass removal is game state. Doorways are space between two pieces.
- **Line of sight:** (1) exact per-piece blocker filter for the pair (Full Cover, Direct Cover, Flying, Close Quarters, Elevation Dead Zone); (2) points every ~0.25" (up to ~0.3" on the largest base) around each base edge (comptime integer offset table); visible if any segment avoids every blocker (exact integer segment-vs-convex-polygon test). Ceiling: may miss gaps thinner than ~0.25" (~0.3" on the largest base).
- **Movement:** only the Leading Model moves along a path (≤ Speed; Charge: Speed + D6); the others are *set* in coherency. Paths use a visibility graph per elevation layer over obstacles grown by gap clearance/2 (Size ≤ 2 → 1", 3+ → 3") as integer polygons with flat-cut corners; access points link layers; Dijkstra. The command holds the endpoint plus optional waypoints (to route around grass). Ceiling: corner paths up to ~4% long.
- **Reachable-area highlight:** exact for the leader (Dijkstra once per drag, a 0.25" display grid); a green/red outline per follower. An out-of-range drop clamps to the nearest reachable point.
- **Auto-coherency:** one `placeFollowers()` shared by the browser helper and the engine. Greedy, closest to the leader first, target = old position + the leader's move, exhaustive grid search (0.25" steps, within 3" first, then outwards), retried in 2 other orders; a Deploy not In Coherency is refused. A model is a casualty only if the engine's run also finds no spot (ruling **R-001**: judged per model, given the others' positions).

### 6.8 Hidden information

The only secret is the opponent's **undeployed roster under Closed Lists**. `view(state, player)` replaces it with a count. No event names a hidden unit except those that reveal it in full: `unit_deployed` and `unit_revealed`. A hidden unit is revealed when it is deployed, named as a target, named to activate next (R-170), or uses an ability from Reserves, and at the latest as the game ends. Open Lists: view = full state minus the seed (always, even once the game is over; only `export.json` carries it, for finished games). Spectators get a view with both rosters hidden; replays show everything once the game is over. For the table option, resumes and exports see the [ADR-0012](docs/adr/0012-hidden-info-per-player-view.md) amendment.

### 6.9 Engine tests

- **Scenario tests** as Zig `test` blocks with a `Scenario` helper (setup ZON + commands), asserting key facts. Each names its `rules_version`. Sources: rulebook examples and diagrams, FAQ, rulings, the weird cards.
- **One fuzz property test:** random legal commands → no crash, `apply(events)` equals the `step` state, same seed + commands → same hash.
- **Replay corpus** in `engine/tests/replays/<ver>/`: real games copied in by hand. Check 1: for each live version, re-run `step` and compare events. Check 2: for every replay, `apply` to the end without error.
- Deterministic simulation testing for server and rooms: later, if needed.

## 7. Server modules and seams

Each module exposes a small Zig interface and is constructed in `main.zig`. Modules never reach into each other's internals or share mutable globals.

| Module | Owns | Interface | Future split |
|---|---|---|---|
| `http` | Routing, JSON, `/ws` hub, static files in dev mode | — (edge) | Stays in every API node |
| `auth` | Users, password hashes, sessions, Discord OAuth, email links | `Auth.verify(cookie) → UserId` | Stays in API nodes |
| `lists` | Army lists, legality via `engine.lists.validate` | `Lists.*` | Stays in API nodes |
| `lobby` | Open tables, matchmaking queue, list submission, draft, chat | `Lobby.*`; calls `RoomHost.ensure` | Becomes the matchmaker service |
| `rooms` | Live games: state, command log, clock (disconnect timers: not built) | `RoomHost` | **Dedicated game servers** |
| `store` | All SQL | `UserStore`, `ListStore`, `GameStore`, … | **Swap SQLite for Postgres** |
| `notify` | Push to a user or channel | `Sockets.sendToUser(user, bytes)` | Cross-node pub/sub |

### The seams that matter for scaling

1. **Only `store` knows SQL.** Portable SQL where reasonable.
2. **Game rooms are actors.** A room owns its state and is used only inside a step of its game's channel (`rooms/channel.zig`), which finds it with `RoomHost.locate`. Nothing keeps a pointer to a room between steps.
3. **`RoomHost` holds the rooms in memory:** `ensure` loads one and opens its channel, `locate` finds it, `unload` drops it. It is one concrete type; a `RemoteRoomHost` behind a common interface is later work.
4. **The browser never assumes where a game lives.** `GET /api/games/:id` returns the WS endpoint for the game's channel. Today it is the tab's own `/ws`; after a split it can be another host, and the tab opens a second socket there.
5. **The command log is the source of truth.** Every accepted command is appended to `game_commands` before its events go out. A room is rebuilt anywhere from `(setup, seed, rules_version, commands)`.
6. **Sessions live in the database.** Any API node can authenticate any request.
7. **Clock, RNG and IDs are injected.** No hidden `now()` or global RNG in modules.

## 8. Game protocol

**One WebSocket per tab** (`/ws`), authenticated by the session cookie. Every message is an envelope:

```
{ channel, seq, type, payload }      channel = "lobby" | "game:<id>" | "chat:<id>"
```

A tab subscribes to a game's channel when it opens the game. Everything outside live updates is plain HTTP + JSON.

```
client → server   subscribe    { last_seq }
server → client   view         { view, room }                  // on every subscribe
client → server   command      { client_id, command }
server → client   events       { events[], hash, ack, room }   // ack: the sender's copies only
client → server   play_on      {}                              // after a loss on time
client → server   save         { action, offer }               // propose | accept | withdraw
server → client   room         { room }                        // a change without a command
server → client   reject       { client_id, reason }           // reason: engine | room
server → client   presence     { player, connected }           // not sent yet
server → client   refused      { reason }                      // a notice: the channel cannot be had or used
client → server   unsubscribe  {}
```

- **A game subscribe always answers with a full view**; `last_seq` is ignored, so a server restart, where seqs start again, needs nothing extra.
- **`room`** is the clock, the result, the play-on agreement (`play_on`, `untimed`), the save agreement (`save`, `save_offer`, `saved`) and `closed` (ended by something the log does not hold). `events.hash` is the hash of the receiver's own view.
- **`reject` and notices carry `seq` 0**, outside the channel's stream, and go to one socket; the client must not drop them as old.
- **Room entries:** the log also holds the rows the room writes itself (`flag`, `play_on`, `save`, `save_withdraw`, `clock_pause`, `clock_resume`), with no user.

- **Reconnect** resubscribes each channel; the lobby and games answer with a snapshot.
- **Clock** (chess clock per player, F4): the room owns it, using the injected clock and command timestamps; the browser only displays it. It runs for the player on top of the decision stack. When it reaches zero that player loses (F5); the room records the result and the engine is not told. If both players agree, the game plays on untimed from the same state, without changing the result. Default lengths: Skirmish 45 min, Standard 90 min per player (F4).
- **Disconnect** (F6, not built): the room waits 3 / 5 / 8 min depending on how long the game has run, then offers the opponent "claim win / keep waiting".
- **Save and resume** (F7): saving marks the game `saved`. Resuming creates a child game (`parent_game_id`, `parent_seq`) with the same `rules_version` and locked lists, rebuilt by re-running the parent's commands up to `parent_seq`. `POST /api/games/:id/resume` opens a table: a player of the saved game hosts and keeps their side, anyone may take the other, and only the clock, privacy and name can change (a private game resumes private). The child starts with a full clock; at most 32 games chain. Resumed games are always unranked. A casual game is saved by either player; saving a ranked game needs both players (its maker or any command withdraws the offer, an acceptance names the offer it answers, and each seat has 5 offers a game), and ends it with no result. A game with a result cannot be saved.
- **Restart:** rooms rebuild from `game_commands` when someone reconnects. A room nobody follows unloads after 30 min idle, and a timed game that ran out while unloaded records its loss on time when it loads again (dated when the clock hit zero, except one that hit zero in the last second before a shutdown, dated at the resume). At most 256 rooms are loaded: one more evicts the longest idle of those that may unload. On SIGTERM each loaded room logs `clock_pause`, and `clock_resume` on rebuild, so downtime isn't charged to its players; a game unloaded at the time is charged the downtime (ADR-0013).
- **Spectators** subscribe read-only to a public view.
- **Wire format** is JSON from `std.json` on the same Zig structs; `engine.d.ts` is generated, so browser types can't drift. Binary encoding only if profiling says so.

## 9. Frontend

- **Solid SPA** with Solid Router. HTTP data via TanStack Query; game state in Solid stores fed by `/ws`. Lobby messages invalidate matching queries (e.g. game finished → history).
- **Canvas for the board, DOM for everything else** (match bar, side panels, action bar, prompts, dice tray, chat).
- **Touch first.** All input through Pointer Events. Nothing is hover-only or keyboard-only; every shortcut has a visible button. Drag offset + zoom lens for precise placement. On phones the side panels become bottom sheets. One responsive app, no separate mobile app.
- **Gestures:** pinch / wheel zoom around the pointer; two-finger drag or a drag on empty board pans; a drag starting on a unit moves it; fit-table button (`F`). The camera is local state, never sent.
- **One activation:** tap a unit → action bar from wasm `legalActions()` → preview (reach, targets, dice counts) → Confirm or Cancel → events animate → opponent prompt with the default pre-selected (never a Colour). (Screen behaviour: PRODUCT H1–H8.)
- **Board tools** (from the design): Ruler (Tab), Line of sight (S), Grid (G). Effect bubbles (E) and Starting zone of influence (Z) return when the board draws them.
- **Styling:** `theme.css` + `mob.css` from the handoff are the source of truth. Component classes are imported unchanged into `@layer components`; tokens are mapped with `@theme inline { --color-bg0: var(--bg0); … }` so Tailwind utilities follow the faction theme swap (root class `sc terran|protoss|zerg`). Utilities are for layout. Colours only through theme tokens: no arbitrary values, `dark:`-style variants only for real exceptions, and a CI grep for stray hex/rgb.
- The phone game screen needs a design pass before game-screen work; the handoff covers phone screens for everything else.

## 10. HTTP API (initial sketch)

```
GET    /api/health
POST   /api/auth/register | /api/auth/login | /api/auth/logout | /api/auth/guest
POST   /api/auth/verify-email | /api/auth/reset/request | /api/auth/reset/confirm
GET    /api/auth/discord/start | /api/auth/discord/callback   (also "connect Discord")
GET    /api/me                    PUT /api/me (username, icon, settings)   DELETE /api/me
POST   /api/me/password           DELETE /api/me/discord
GET    /api/lists                 POST /api/lists   PUT/DELETE /api/lists/:id
POST   /api/lists/:id/validate
GET    /api/users/:id             GET /api/users/:id/history   GET /api/leaderboard
GET    /api/tables                POST /api/tables
GET    /api/tables/:id            PUT /api/tables/:id
POST   /api/tables/:id/join | /api/tables/:id/leave | /api/tables/:id/start
PUT    /api/tables/:id/seat
GET    /api/games/:id             → ws, channel, players, status, rules_version, ranked, seat, clock
GET    /api/me/game               → the caller's newest live game, if any
POST   /api/games/:id/resume      → a table that resumes a saved game
GET    /api/games/:id/export.json → setup + seed + game_commands; finished games only (the seed leaves the server only here; withheld after a loss on time that may be played on, ADR-0029); rate-limited per address
GET    /api/games/:id/replay      → the start view (nothing hidden) + each command's events; finished games only, the export.json gate; signed in; rate-limited per address, from export.json's allowance. The server builds the start view: a resumed game's seed stays on it (ADR-0029)
GET    /ws
```

Planned, not built: `POST/DELETE /api/matchmaking/queue`.

Built so far (`server/src/routes.zig`): `/api/health`, register, login, logout, guest, `/api/me` (GET, PUT,
DELETE), `/api/me/password`, `DELETE /api/me/discord`, verify-email, reset request and confirm,
Discord start and callback, lists (CRUD and validate), `/api/users/:id`, `/api/users/:id/history`,
`/api/leaderboard`, tables (list, create, get, update, join, leave, seat, start),
`/api/games/:id`, `/api/games/:id/resume`, `/api/me/game`, `export.json`, `/api/games/:id/replay`, `/ws` with the lobby and game rooms. Matchmaking
is not built. A Custom table sets its own Minerals and Gas limits, checked against the engine's
maxima. The web also has `/game/:id/replay` (opened from History), `/dev/game`, `/dev/gallery`,
`/dev/cards?v=<ver>` (card preview of one version's data) and `/dev/maps` (the map builder).

## 11. Data

### Schema sketch (SQLite, portable to Postgres)

```
users(id, username UNIQUE, email NULL UNIQUE, email_verified_at, password_hash NULL,
      discord_id NULL UNIQUE, icon_id, settings_json, flags, created_at, deleted_at)
sessions(token_hash, user_id, expires_at)
email_tokens(token_hash, user_id, kind 'verify'|'reset', email, expires_at, used_at)
achievements(user_id, achievement_id, rank, progress, unlocked_at)
lists(id, user_id, name, faction, scale, payload_json, updated_at)
games(id, status, settings_json, setup_json, map_id, mission_id, deployment_id, seed,
      rules_version, ranked, parent_game_id, parent_seq, created_at, ended_at, winner_user_id)
game_players(game_id, user_id, seat, list_snapshot_json, vp, result)
game_commands(game_id, seq, user_id, ts, command_json, events_json)   PK(game_id, seq)
chat_messages(id, channel, user_id, text, ts)
```

- A password account has a unique email; a Discord account has no email (OAuth scope `identify`). Each account has a password or a Discord id, except a guest (`users.flags` bit 0), which has neither and is deleted once its session ends (ADR-0030). Discord can be connected to a password account.
- **Passwords:** Argon2id (std), m = 19 MiB, t = 2, p = 1, PHC string, rehash at login if raised. At most ~4 concurrent hashes; login and reset rate-limited.
- **Sessions:** random 32-byte token in an `HttpOnly; Secure; SameSite=Lax` cookie; the DB stores only its sha256; 30-day sliding expiry. A guest's cookie has no `Max-Age` (it goes when the browser closes) and its session expires after 24 h idle.
- **Email tokens:** a verify or reset link carries a random token; the DB stores only its hash, with the email it was sent to, an expiry and a used time (single use).
- **Account deletion:** one transaction wipes email, password, Discord id, sessions, lists, settings, icon and achievement progress, and replaces chat text with "[deleted]". The user row and username stay on finished games (username reserved forever). Unfinished and saved games are conceded, except saved games that are ranked (they ended with no result) or already resumed (they go on in the child).
- **Game logs** stay as `game_commands` rows. Rebuilds and `export.json` read them; a single replay read path (`loadReplay`) is not built. Cost-cut plan, only when needed (e.g. DB > 5 GB): (1) zstd-archive finished games into one blob row each; (2) move blobs to object storage; (3) drop commands of retired versions, keep events.

### Migrations

- Numbered `.sql` files in `/migrations`, embedded in the binary.
- On boot: read `PRAGMA user_version`, apply every newer file in one transaction, set the new version. Refuse to start if the DB is newer than the binary.
- Expand then contract: drops and renames happen one release after the code stops using them.

### Backups

Nightly `sqlite3 .backup` to object storage, kept 14 days, from the first VM deploy. A restore is tested before inviting people beyond the friends playtest.

## 12. Environments

| Environment | Where | Database |
|---|---|---|
| Local | Your machine: `zig build run` + Vite dev server | `dev.db`, seeded |
| Playtest | One tester's machine; `tailscale serve` gives `https://<machine>.<tailnet>.ts.net`; the server serves static files itself | `dev.db` |
| Prod (after the playtest is stable) | One small VM, a domain, Caddy | `prod.db` |

- **Playtest:** other testers join the tailnet and open the URL in a browser; they run nothing else. Discord redirect URIs: the tailnet URL plus `http://localhost:…`. Email links go to the server log. Limits: games run only while the host is on.
- **Moving to the VM** is a deploy: copy the binary and the SQLite file.
- Preview environments for branches: later, if needed (a branch binary on its own port with its own SQLite file; never `prod.db`).

## 13. Deploys

- CI builds and tests, then `scp` the binary + web assets and `systemctl restart`.
- No blue/green: one binary runs every live rules version, rooms rebuild from `game_commands`, browsers show "Reconnecting…" and resync by seq, and the clock pauses around a graceful shutdown. A crash still charges the gap to the player on top (accepted).
- New rules versions deploy the same way. Running games keep their version; new games get the newest.

## 14. CI and Zig upgrades

GitHub Actions on every push and PR, Zig 0.17.1:

1. Engine `zig build test`: scenarios, rulings, diagram tests, dice golden test.
2. Fuzz property test, bounded (~60s).
3. Replay corpus checks 1 and 2 (§6.9).
4. Data: comptime ZON typing + convex-terrain check.
5. Builds: server, `engine.wasm`, generated TS + data JSON, with a diff check that generated files are committed and current.
6. Server `zig build test`.
7. Web `tsc --noEmit` + `vite build` + stray-colour grep.

Not in CI: the phone performance gate (manual, §16) and deploys (manual).

**Zig upgrades** go on a dedicated branch, only once `http.zig` and `websocket.zig` support the new version. Merge when everything above passes, including the dice golden test and both replay checks. Never in the week a unit drop ships.

## 15. Scaling path

Each stage is triggered by a measured problem, not by anticipation.

| Stage | Trigger | Change | Seam it relies on |
|---|---|---|---|
| 0 | — | One VM, one process, SQLite | — |
| 1 | CPU or RAM saturated | Bigger VM | — |
| 2 | Several app nodes, SQLite write contention, or HA | `store` → **Postgres** (new `PostgresStore`, data migrated once) | Only `store` knows SQL |
| 3 | Games dominate load, or game updates without touching the API | **Dedicated game servers**: `RemoteRoomHost` spawns rooms elsewhere; the API returns that host's WS endpoint; a room registry maps `game_id → host` | `RoomHost`, actor rooms, endpoint from API, command log |
| 4 | API needs more than one node | **Parallel API servers** behind Caddy / a load balancer; `notify` gets a cross-node backend (Postgres `LISTEN/NOTIFY` first) | DB sessions, `notify` |

Recovery at every stage uses the same rule: a room can be rebuilt on any host from its command log.

## 16. Build plan

**Step 0 (one short branch):** the monorepo and one `zig build` (engine lib, server, wasm, generated TS), Vite web app with Tailwind + `theme.css`, CI. Real types for `Command`, `Event`, `Decision`, `GameView`; `newGame / step / apply / view / legalActions` stubbed. One hand-written fixture `GameView` JSON (2 units, 1 map). One draft faction in ZON. The WS envelope.

Then two pillars in parallel (separate branches or worktrees):

- **Pillar A, shell:** web shell (theme, components, sign-in, lobby, open tables, profile, settings, list builder), the server's ordinary parts (SQLite + migrations, auth, sessions, Discord, email links, users, lists CRUD, tables, `/ws` hub with the `lobby` channel), and the DOM half of the game screen against the fixture. List legality (`engine/src/lists.zig`) is the first real engine function, or a stub that accepts everything at first.
- **Pillar B, game:** engine geometry → **geometry gate** → game loop (decision stack, `Ctx`, dice, rules versions, `view()` seam) → canvas board → game room on `game:<id>` (`game_commands`, clock, timers).

**Geometry gate** (before game-loop work):
1. Every rulebook geometry diagram (~20) is a passing scenario test.
2. The wasm demo page (one map, drag a unit, move shading, auto-coherency, LoS toggle, ruler) is tried by both leads for 10 minutes with nothing wrong.
3. Shading and LoS toggle under ~50 ms for a 10-model unit **on a mid-range phone**.

**Merge** when Pillar B's room is real: swap the fixture for the live channel → **first playtest** over Tailscale (desktop; friends, real accounts, list builder, open tables). Pillar B is the long pole and sets the date; Pillar A's spare time goes to data entry, then mobile layouts. Playtest content: wave 1, Raynor's Raiders vs Khalai (A6).

**After the playtest**, in the product's cut order (last listed is cut first): mobile game screen → matchmaking + ratings → helper polish → Closed Lists redaction → icons → achievements → replays UI. VM + domain + backups before inviting beyond friends.

## 17. Open questions and risks

- **Deferred design:** the exact `Ctx` shape; list legality rules; after the playtest: matchmaking algorithm, rating system (ranked only), achievements computed from events (ranked only), chat report/mute storage.
- **Card data source** unknown: decides extraction script vs typing by hand. Data entry may take longer than code.
- **Phone game screen** not designed yet.
- **Zig churn:** pre-1.0 std and ZON changes. Mitigation: pinned version, thin wrappers, golden and replay tests gating upgrades.
- **Engine scope:** geometry (LoS, coherency, gaps, templates) is the largest and riskiest part. Built first, behind the geometry gate.
- **IP:** StarCraft is Blizzard's trademark; rules, stats and card text are Archon's. Decide before going public whether to seek permission, stay private, or have users supply content. (Not legal advice.)
