# ARCHITECTURE.md — StarCraft TMG Online

Status: **agreed baseline, v0.1** (2026-12-06). Change this file when a decision changes.

Whiteboard: https://claude.ai/artifact/HLvkM8Nuk4ob61RfHH9Yj2

---

## 1. What we are building

A web app where players build army lists and play full games of *StarCraft: Tabletop Miniature Game* against each other, with a complete rules engine enforcing every rule. Nothing to install.

Feature scope (from the site document): accounts (password + Discord login), player icons and achievements, list builder, matchmaking and open tables, the full game (map, deployment, missions, 5 rounds × 4 phases, alternating activation), replays from the recorded action log, and quality-of-life helpers (move-range highlight, auto-coherency, LoS toggle, dice-count preview).

## 2. Principles

1. **Lean and handmade.** Few moving parts, written by us, understood by us. No framework or service unless it removes real work we don't want to own (TLS is the canonical example).
2. **One server first.** One small cloud VM runs everything. We expect it to carry thousands of users.
3. **Seams now, splits later.** The code is one process, but it's cut along the lines where we would later split it into separate servers. A split should mean writing a new implementation of an interface, not rewriting the system.
4. **The rules engine is the product.** Written once in Zig, built for the server (native) and the browser (wasm).
5. **The server is authoritative.** The client predicts and previews; the server decides and rolls the dice.
6. **Cheap.** Target ≈ €6–7 a month plus the domain until real traffic says otherwise.

## 3. System overview

```
Browser                                  One VM
┌──────────────────────┐         ┌──────────────────────────────────────────────┐
│ Solid SPA (TS)       │  HTTPS  │ Caddy  (TLS, routing, gzip, static cache)    │
│ Canvas 2D board      │ ──────▶ │   │                                          │
│ engine.wasm          │   WSS   │   ▼                                          │
│  (previews only)     │         │ zig server  (one process, one binary)        │
└──────────────────────┘         │  ├─ http      API + static files             │
                                 │  ├─ auth      sessions, password, Discord    │
                                 │  ├─ lists     army list CRUD + validation    │
                                 │  ├─ lobby     tables, matchmaker             │
                                 │  ├─ rooms     game rooms, in memory          │
                                 │  │             └─ engine (native)            │
                                 │  └─ store     the only module touching SQL   │
                                 │        │                                     │
                                 │        ▼                                     │
                                 │  prod.db  (SQLite, WAL)  ──Litestream──▶ object storage
                                 └──────────────────────────────────────────────┘
```

## 4. Tech stack

| Layer | Choice | Why |
|---|---|---|
| Rules engine | Zig, no I/O, built native + `wasm32-freestanding` | One implementation of the rules, shared by server and client |
| Server | Zig, single static binary | Speed, small footprint, C interop (SQLite), same language as engine |
| HTTP / WebSocket | Community libs (e.g. `http.zig`, `websocket.zig`) or std, behind our own thin wrapper | Keep swappable; Zig is pre-1.0 |
| TLS, certs, routing | Caddy | Automatic Let's Encrypt, HTTP/2, zero-downtime reload. We don't hand-roll TLS. |
| Database | SQLite (WAL mode), compiled into the binary via `@cImport` | No DB server, no cost, plenty for thousands of users |
| Backups | Litestream to S3-compatible object storage + nightly `.backup` snapshot | Continuous, cheap, restorable |
| Frontend | Solid + Vite + `@solidjs/router`, TypeScript, built to static files | Fine-grained reactivity for game panels, small bundle, no server runtime |
| Board rendering | Canvas 2D, hand-written | Shapes, bases, templates, overlays. WebGL only if profiling demands it. |
| Landing page | One static HTML file | The only page that needs SEO |
| Hosting | Hetzner CX23 class VM (2 vCPU / 4 GB), EU region | Best price/performance; any small VPS works |
| DNS | Cloudflare (free), DNS only | Free, fast; not proxying traffic |
| Domain | At-cost registrar | ~$10–15/year |

**Not used, on purpose:** SolidStart or any SSR (would add a Node/Bun runtime), React, Kubernetes, Docker in production (a systemd unit runs one binary), Redis, a message broker, Postgres (until §12 says so), serverless platforms.

**Pin the Zig version** in `build.zig.zon` / CI. Upgrade deliberately, in its own PR.

## 5. Repository layout

```
/engine          Zig. Pure rules engine. No sockets, files, clock or global RNG.
  /src
  build.zig      targets: native static lib (for server), wasm (for web), test runner
/server          Zig. The single server binary. Depends on /engine.
  /src
    main.zig     wiring only: build implementations, inject them, start
    http/  auth/  lists/  lobby/  rooms/  store/  notify/
/web             Solid + Vite + TS. Imports engine.wasm from the /engine build.
/migrations      0001_init.sql, 0002_….sql  (embedded into the server binary)
/data            Unit cards, tactical cards, missions, deployments, maps (JSON), versioned
/deploy          Caddyfile, systemd units, deploy.sh, litestream.yml
/docs            this file, protocol notes, decisions log
```

Game content (units, weapons, cards, missions, maps, points) is **data, not code**. The engine loads it. Errata and points changes become data PRs.

## 6. Server modules and seams

Each module exposes a small Zig interface (a struct of function pointers or a tagged-union implementation) and is constructed in `main.zig`. Modules never reach into each other's internals or share mutable globals.

| Module | Owns | Interface it exposes | Future split |
|---|---|---|---|
| `http` | Routing, JSON, static files, WS upgrade | — (edge) | Stays in every API node |
| `auth` | Users, password hashes, sessions, Discord OAuth | `Auth.verify(token) → UserId` | Stays in API nodes |
| `lists` | Army lists, validation against faction/slot/points rules (uses engine data) | `Lists.validate(list, table_settings)` | Stays in API nodes |
| `lobby` | Open tables, matchmaking queue, list submission, map/mission draft | `Lobby.*`; calls `RoomHost.create` | Becomes the matchmaker service |
| `rooms` | Live games: state, command log, clocks, connections | `RoomHost` (below) | **Dedicated game servers** |
| `store` | All SQL | `UserStore`, `ListStore`, `GameStore`, … | **Swap SQLite for Postgres** |
| `notify` | Push to a user ("match found", "opponent joined") | `Notifier.send(user_id, msg)` | Cross-node pub/sub |

### The seams that matter for scaling

These rules are cheap to follow today and are what make §12 possible.

1. **Only `store` knows SQL.** Every other module talks to `UserStore`, `GameStore`, etc. Queries are written in portable SQL where reasonable (no SQLite-only tricks in hot paths without a note).
2. **Game rooms are actors.** A room owns its state exclusively and is reached only by messages through its mailbox (`RoomHost.send(game_id, msg)`). Nothing holds a pointer into a room. In-process today, network tomorrow.
3. **`RoomHost` is an interface.**
   ```
   RoomHost.create(config) -> RoomRef { game_id, host_id, ws_url }
   RoomHost.locate(game_id) -> ?RoomRef
   RoomHost.send(game_id, msg)
   ```
   Today: `LocalRoomHost` runs rooms on threads in this process. Later: `RemoteRoomHost` asks a game-server fleet to spawn a room.
4. **The client never assumes where a game lives.** Joining a game returns a `ws_url` from the API; the client connects there. Today it's always the same host; later it can be `gs-3.yourdomain`.
5. **The command log is the source of truth for a game.** Every accepted command is appended to `game_commands` before its events are sent. A room can be rebuilt anywhere from `(setup, seed, engine_version, commands)`.
6. **Sessions live in the database, not in memory.** Any API node can authenticate any request, so API nodes are stateless and can run in parallel.
7. **Clock, RNG and IDs are injected.** No hidden `now()` or global RNG inside modules. Makes tests deterministic and rooms portable.

## 7. Rules engine

Pure Zig, no I/O, caller-provided allocator. Built three ways: native static lib (server), wasm (browser), test binary (CI with rulebook scenarios + FAQ rulings as tests).

### API shape

```
step(state, command, rng) -> Result(events, Rejection)   // server only; validates, rolls dice
apply(state, event) -> state                              // server and client; pure, concrete
query.*(state, …)                                         // client and server; read-only
   legal_actions(unit), move_reach(unit), visible_models(a, b),
   valid_targets(unit, weapon) with dice counts, coherency_fix(unit, placed), …
```

- `step` only runs on the server. The client sends commands, the server returns events with concrete outcomes (dice results, models removed, final positions).
- `apply` is trivially deterministic because events carry results. The client applies the same events to its own copy of the state.
- `query.*` powers all UI helpers in the browser via wasm, so the client can never disagree with the server about what is legal.

### Engine decisions

- **Integer coordinates.** 1 unit = 1/100 inch, `i32`. A 36″ × 54″ table is 3600 × 5400. Distance checks use squared integers, no `sqrt`, no floats in rules decisions. Bases are circles (centre + radius); terrain footprints are polygons.
- **The game is a state machine that waits on a specific player.** State always names who must act next and what is allowed: an activation, a pass, a reaction window ("Concussive Shells?"), a defender choice (casualties, Transfusion), a draft pick. Reactions and defender choices are just more pending decisions.
- **RNG.** Server-side seeded PRNG per game. Seed stored with the game. (Optional later: publish a hash of the seed at game start and the seed at the end, so players can verify the dice.)
- **Versioning.** `ENGINE_VERSION` is bumped whenever rules behaviour changes (FAQ is at v1.3 and still moving). Stored on every game. Replays use the engine version the game was played with; old versions stay buildable from git tags.
- **Wasm boundary.** Exported functions take and return byte buffers. Start with JSON for debuggability; switch hot paths to a compact binary encoding only if profiling says so.

## 8. Game protocol

Transport: **one WebSocket per player per game**. Everything outside a live game is plain HTTP + JSON. Lobby notifications ride a lightweight WebSocket too (or SSE), via `notify`.

The protocol is a **numbered log**, which makes reconnects and replays trivial:

```
client → server   hello      { session, game_id, last_seq }
server → client   snapshot   { seq, state }            // only if last_seq is too old
server → client   events     { seq, events[] }         // everything after last_seq
client → server   command    { client_id, command }
server → client   events     { seq, events[], ack: client_id }
server → client   reject     { client_id, reason }
server → client   waiting    { player, decision, deadline }
server → client   presence   { player, connected }
```

- Each player has a **chess clock** per game. Timeouts trigger a default decision (pass / decline reaction) or forfeit, per table settings.
- Disconnect ≠ loss. Reconnect sends `last_seq` and catches up.
- Spectators (later) are read-only subscribers to the same event stream.

## 9. HTTP API (initial sketch)

```
POST /api/auth/register | /api/auth/login | /api/auth/logout
GET  /api/auth/discord/start | /api/auth/discord/callback
GET  /api/me                      PATCH /api/me (icon, settings)
GET  /api/lists                   POST /api/lists   PUT/DELETE /api/lists/:id
POST /api/lists/:id/validate
GET  /api/tables                  POST /api/tables (open table)  POST /api/tables/:id/join
POST /api/matchmaking/queue       DELETE /api/matchmaking/queue
GET  /api/games/:id               → { ws_url, players, status }
GET  /api/games/:id/replay        → setup + engine_version + events
GET  /api/users/:id/history
GET  /ws/notify                   GET /ws/game/:id
```

## 10. Data

### Schema sketch (SQLite, portable to Postgres)

```
users(id, name, email, password_hash, icon_id, settings_json, flags, created_at)
oauth_accounts(user_id, provider, provider_user_id)
sessions(token_hash, user_id, expires_at)
achievements(user_id, achievement_id, unlocked_at)
lists(id, user_id, name, faction, scale, payload_json, data_version, updated_at)
games(id, status, settings_json, map_id, mission_id, deployment_id,
      seed, engine_version, data_version, created_at, ended_at, winner_user_id)
game_players(game_id, user_id, color, list_snapshot_json, vp, result)
game_commands(game_id, seq, user_id, command_json, events_json, at)   PK(game_id, seq)
```

Users keep only game ids in their history (via `game_players`); the game itself lives once, in `games` + `game_commands`. A finished game's log can later be compacted into one compressed blob.

### Migrations

- Numbered `.sql` files in `/migrations`, embedded into the binary.
- On boot: read `PRAGMA user_version`, apply every newer file in one transaction, set the new version. Refuse to start if the DB is *newer* than the binary.
- **Expand, then contract.** A release may only add tables/columns or add data. Drops and renames happen one release later. This is what lets blue and green share `prod.db` during a deploy.

### Backups

- **Litestream** streams the WAL continuously to object storage (≈ 1 second of loss at worst).
- **Nightly snapshot** with `.backup`, kept 30 days.
- **Monthly restore drill.** The same restore script produces preview databases (§11).

## 11. Environments and deploys

| Environment | Where | Database |
|---|---|---|
| Local | Your machine, `zig build run`, plain HTTP on :8080, Vite dev server for /web | `dev.db`, seeded |
| Playtest | Your machine shared over Tailscale (§11.3) | `dev.db` |
| Preview | Prod VM, extra process on its own port, `previewN.yourdomain` | Restored copy of last backup (scrubbed) |
| Prod | Prod VM, `play.yourdomain` | `prod.db` |

### 11.1 Prod deploy: blue/green on one box

1. CI builds and tests; copies the new binary + web assets to the VM.
2. Start the new version on the idle port (:8002). It runs expand-only migrations.
3. `caddy reload`: new HTTP requests and new game connections go to :8002.
4. The old process (:8001) stops accepting new games, finishes its open games, then exits. Until it exits, rollback is switching Caddy back.

A game stays on the process that created it (its `RoomRef.ws_url`), which also guarantees it runs on the engine version it started with.

### 11.2 Branch previews

- One to three **fixed preview slots** (`preview1.yourdomain` …) so the Caddyfile and certificates stay static. Wildcard subdomains come later if needed (needs DNS-challenge or on-demand TLS in Caddy).
- A preview is the branch binary on its own port with its **own** SQLite file. **Never point a preview at `prod.db`.**
- For risky features in prod: a `flags` column on users checked in code. No percentage-rollout infrastructure.

### 11.3 Local playtesting over Tailscale

Before we pay for a VM, the server runs on a dev machine and friends connect through Tailscale:

- **Friends on your tailnet** (they install Tailscale; you share the machine with them): they open `https://<machine>.<tailnet>.ts.net` served by `tailscale serve`, which gives real HTTPS with no Caddy and no open ports.
- **Friends without Tailscale:** `tailscale funnel` exposes the same URL publicly. Fine for playtests; not a production host.
- Friends do **not** run a copy of the server. They use the browser against your machine. (They only run their own copy if they are developing.)
- Limits: the game is down when your machine sleeps, and your home upload speed is the ceiling. Fine for a handful of testers.

## 12. Scaling path

Each stage is triggered by a measured problem, not by anticipation.

| Stage | Trigger | Change | Seam it relies on |
|---|---|---|---|
| 0 | — | One VM, one process, SQLite | — |
| 1 | CPU or RAM saturated | Bigger VM (vertical scaling is cheap and goes far) | — |
| 2 | Need several app nodes, or SQLite write contention, or HA | Move `store` to **Postgres** (managed or on its own VM). New `PostgresStore` implementation; data migrated once. | Only `store` knows SQL; portable queries |
| 3 | Games dominate load, or we want game updates without touching the API | **Dedicated game servers.** The matchmaker (`lobby`) asks a `RemoteRoomHost` to spawn rooms on game-server processes/VMs; API returns that server's `ws_url`; a room registry (table in Postgres) maps `game_id → host`. | `RoomHost` interface, actor rooms, `ws_url` from API, command log |
| 4 | API traffic needs more than one node | **Parallel API servers** behind Caddy/a load balancer. Stateless thanks to DB sessions. `notify` gets a cross-node backend (Postgres `LISTEN/NOTIFY` first). | Sessions in DB, `Notifier` interface |

Recovery at every stage uses the same rule: a room can be rebuilt on any host from its command log.

## 13. Cost (Dec 2026 prices)

| Item | Cost |
|---|---|
| VM (Hetzner CX23 class, EU) | ≈ €6/month incl. IPv4 |
| Object storage for backups | cents, or a free tier |
| DNS (Cloudflare) | free |
| Domain | ≈ $10–15/year |
| TLS (Let's Encrypt via Caddy) | free |
| **Total** | **≈ €6–7/month + domain** |

Hetzner's cheapest plans were intermittently unavailable to order in late 2026; any comparable VPS works (Hostinger KVM, Fly.io with a volume). Serverless platforms (Vercel, Cloudflare Workers) don't fit the long-lived game-room model without a redesign.

## 14. Open questions and risks

- **Preview data:** scrubbed copy of prod, or seed data? (Leaning: scrubbed copy of last night's backup.)
- **IP:** StarCraft is Blizzard's trademark; rules, stats and card text are Archon's. Decide early whether we seek permission, stay private, or have users supply content. (Not legal advice.)
- **Zig churn:** pre-1.0 std changes between releases. Mitigation: pinned version, thin wrappers around third-party libs.
- **Engine scope:** geometry (LoS, coherency, gap clearance, templates) is the largest and riskiest part. Build it first, test it against rulebook examples and FAQ rulings.

## 15. Suggested build order

1. `/engine`: data model, integer geometry, LoS + cover, movement + coherency, with tests from the rulebook diagrams.
2. Engine wasm build + a bare canvas page that draws a map and runs `query.move_reach` / `visible_models`.
3. Engine game loop: phases, activations, passing, supply, scoring, reactions as pending decisions.
4. `/server`: store + migrations, auth, one game room over WebSocket, command log, reconnect.
5. Lists + validation, lobby + open tables, then matchmaking.
6. Playtest over Tailscale. Then VM, Caddy, Litestream, blue/green script.
