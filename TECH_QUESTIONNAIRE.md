# StarCraft TMG Online — Tech & UX Questionnaire

**Purpose:** the engineering and screen-design decisions that belong to the lead engineer. Covers the technical side of sessions 2–6 and 8, plus all of session 7 (game screen UX) and session 9 (architecture re-check) from `TO_GRILL.md`.

**From / To:** Lead engineer (self). **How your answers will be used:** they update `ARCHITECTURE.md` and become the build plan.

## Context

Baseline is `ARCHITECTURE.md` v0.1: Zig rules engine (native + wasm), Zig server, SQLite, Solid SPA with a hand-written Canvas 2D board, one VM. Product questions went to the product/game lead in `PRODUCT_QUESTIONNAIRE.md`. Several questions here depend on those answers; they are marked **⇄ depends on PRODUCT X**. ★ marks the option I'd currently lean towards: something to argue with, not a decision.

## How to answer

Tick an option (☐ → ☑) or write your own. Answer the ones without a ⇄ first; come back to the rest when the product answers are in. Sections T1–T4 matter most: they hold the engine risk.

---

## T1. Content data model (session 2)

### T1.1 How are card and unit abilities described?

_Why this matters: the open question from session 2. Pure data is cleanest, but one-off abilities may not fit a fixed schema. ⇄ depends on PRODUCT B1, B2._

☐ Pure data: every ability is a combination of fields the engine already understands
☐ ★ Data + effect primitives: abilities are data that compose a fixed set of engine-defined effects/triggers/conditions ("on X, if Y, do Z"); the rare ones that don't fit get a named hook in Zig
☐ A small scripting DSL interpreted by the engine
☐ Zig code for each card, data only for stats
☐ Decide after research: how comparable digital card/miniature game engines do it

**Answer:** Zig functions per ability on a `Ctx` API (free reads; changes only through append-only, event-emitting methods). Data holds stats, points, keywords, text and ability ids. See `TECH_GRILL_LOG.md`.

### T1.2 Test case: do the product lead's "weirdest cards" (PRODUCT B2) fit the chosen model?

_Write each card and how the data would describe it. Any that can't be described decide T1.1._

**Answer:** Mostly moot after T1.1; the weirdest cards become a stress test for the `Ctx` API. See `TECH_GRILL_LOG.md`.

### T1.3 What file format holds the content?

☐ ★ JSON (one file per faction / card type), checked by a schema
☐ ZON (Zig-native), converted to JSON for the web
☐ Spreadsheet (easy to enter), exported to JSON by a script
☐ Other:

**Answer:** ZON, one file per unit/card/mission/map, typed by Zig structs, enum-literal ids. `zig build` generates the browser JSON and TS types. See `TECH_GRILL_LOG.md`.

### T1.4 How is the data entered?

☐ ★ By hand in JSON with schema validation + autocomplete in the editor
☐ A spreadsheet, exported by a script
☐ A small internal web editor
☐ Parsed from the rulebook / card PDFs, then corrected by hand

**Answer:** _In progress, see `TECH_GRILL_LOG.md`._

### T1.5 How is a content change versioned?

_ARCHITECTURE.md already stores `data_version` per game and list._

☐ ★ One `data_version` for the whole `/data` folder, bumped on any change; old versions kept via git tags
☐ A version per faction / file
☐ Content-hash of the data bundle

**Answer:**

### T1.6 Does the engine embed the data at build time or load it at runtime?

☐ Embedded (`@embedFile`), one binary = one data version
☐ ★ Loaded at runtime, with several data versions available at once (old games keep their version)
☐ Embedded in the server, fetched by the browser

**Answer:**

### T1.7 How is the data checked against the printed cards? ⇄ PRODUCT B7

☐ ★ A generated card preview page (render each data card like the printed card) for side-by-side review
☐ Spot checks by playing
☐ Unit tests per card

**Answer:**

---

## T2. Rules engine (session 3)

### T2.1 How is "who must act next, and what can they do" represented?

☐ ★ A stack of pending decisions (activation, reaction window, defender choice, draft pick); top of stack = who acts
☐ A flat phase/step enum + flags
☐ An explicit state-machine table

**Answer:**

### T2.2 How are undo and manual overrides implemented? ⇄ PRODUCT C1, C2

☐ No undo needed
☐ ★ Undo = rebuild state from the command log minus the last N commands; overrides are a special "adjust" command that is itself logged
☐ Snapshots of state after each command; undo restores a snapshot
☐ Both: snapshots every N commands + log replay

**Answer:**

### T2.3 How fine-grained are events?

_Why this matters: events drive client animation, replays and the hidden-info filter (T4)._

☐ ★ Small, concrete events (model moved, dice rolled with results, wound applied, model removed)
☐ One big "state diff" per command
☐ Small events plus a periodic state hash, to detect client desync

**Answer:**

### T2.4 How are house rulings recorded? ⇄ PRODUCT C3

☐ ★ A `RULINGS.md` with an id per ruling; each ruling has a matching engine test named after it
☐ Comments in the code
☐ Shown in-game, from data

**Answer:**

### T2.5 What is the engine test strategy?

☐ ★ Scenario tests: a setup + commands → expected events, written from the rulebook examples and the FAQ, as files in `/engine/tests`
☐ Unit tests per function only
☐ Property / fuzz tests on top of scenarios (e.g. random legal commands never crash, replay = same state)

**Answer:**

### T2.6 How do old engine versions run for old games and replays?

☐ ★ Games finish on the process/version that started them (blue/green); replays carry stored events, so they need only `apply`, not old `step`
☐ Keep old engine builds loadable side by side
☐ Migrate old logs to the new engine version

**Answer:**

### T2.7 How are dice rolled?

☐ ★ One seeded PRNG per game in the room, injected into `step`; seed stored with the game
☐ A PRNG per player
☐ Fresh secure random per roll (no replay from seed)

**Answer:**

---

## T3. Board geometry (session 4)

### T3.1 How does a player move a multi-model unit?

_The core interaction of the game. ⇄ check against PRODUCT C5 (defaults vs asking)._

☐ ★ Drag the Leading Model; the rest auto-place in coherency; any model can be adjusted afterwards
☐ Drag each model, then "put in coherency" for the rest (as in the site doc)
☐ Both, chosen in settings

**Answer:**

### T3.2 How precise is placement?

☐ ★ Free placement in engine units (1/100 inch), no snap
☐ Free, with a snap to the nearest legal spot when dropped on an illegal one
☐ A coarse grid

**Answer:**

### T3.3 Is the move-range highlight exact or a guide?

☐ Exact for every model
☐ ★ Exact for the Leading Model (reachable area with gap/size rules); the engine validates the final placement of the rest
☐ A guide only; the engine validates the final move

**Answer:**

### T3.4 What shapes do bases and terrain have?

☐ ★ Bases: circles and ovals (check whether any unit uses oval bases); terrain: polygons
☐ Circles only
☐ Everything as polygons

**Answer:**

### T3.5 What does a terrain piece contain in the map file? ⇄ PRODUCT D2

Tick all that apply:
☐ Footprint polygon
☐ Size (feeds LoS "Effective Size" and gap rules)
☐ Type / keywords (blocking, area, impassable…)
☐ Special rules
☐ Art reference (image + transform)
☐ Other:

**Answer:**

### T3.6 How is line of sight computed?

_Rulebook: a straight line from any part of one base to any part of the other, blocked by terrain with Effective Size ≥ 1, plus a Close Quarters override._

☐ ★ Exact 2D: test whether any base-to-base "visibility corridor" avoids every blocking polygon (tangent lines + segment/polygon tests), integer maths only
☐ Sample N points on each base and test segments (simpler, approximate)
☐ A raster/grid approximation

**Answer:**

### T3.7 How is reachable area / pathing computed?

☐ ★ Visibility graph or navmesh over terrain inflated by base radius, with gap-width checks by unit Size
☐ Grid-based flood fill at a fine resolution
☐ No pathing: only straight-line distance + "path exists" check

**Answer:**

### T3.8 How does auto-coherency place models?

☐ ★ Greedy: place each model at the nearest legal spot to its previous position, then fix links
☐ Search for a placement that keeps models closest to where they were (optimisation)
☐ Fixed formations (line, blob, spread), the player picks one

**Answer:**

### T3.9 What does the engine geometry milestone have to pass before moving on?

_ARCHITECTURE §15 says geometry first, tested against rulebook diagrams._

☐ ★ Every rulebook diagram on LoS, coherency, gaps and engagement range turned into a passing scenario test
☐ A playable demo page, tests later
☐ Both

**Answer:**

---

## T4. Hidden information (session 5)

### T4.1 How does the server keep secrets from the opponent's browser? ⇄ PRODUCT E1, E2

_Conflict found: ARCHITECTURE §7 says the client applies the same events to a full copy of the state._

☐ Nothing is secret, the full state goes to both players
☐ ★ The server sends each player a filtered view: events are redacted per player (e.g. "a unit was deployed from reserve" without its identity for Closed Lists; HIDDEN models still shown if the rules say position is public)
☐ The client gets the full state but the UI hides things (insecure, easy to cheat)

**Answer:**

### T4.2 How do browser queries (`query.*` in wasm) work with a partial state?

☐ ★ Queries only need public information, so they run on the player's filtered view; anything that needs secret info is server-only
☐ Some queries become server round-trips
☐ Not an issue (nothing is secret)

**Answer:**

### T4.3 How are dice made verifiable? ⇄ PRODUCT E3

☐ Not done
☐ ★ Publish a hash of the seed at game start, reveal the seed at the end; a replay check proves every roll
☐ Show every roll's raw random number

**Answer:**

### T4.4 What does a spectator stream contain? ⇄ PRODUCT E4

☐ No spectators in v1
☐ The public view only
☐ The full view, delayed by N minutes

**Answer:**

---

## T5. Server and multiplayer (session 6)

### T5.1 Where is the clock enforced? ⇄ PRODUCT F4, F5

☐ ★ In the room on the server, using the injected clock; the client only displays it
☐ The client reports its own time

**Answer:**

### T5.2 How does a paused or interrupted game come back? ⇄ PRODUCT F6, F7

_Rooms live in memory; a server restart or a game paused for days must survive._

☐ ★ Rebuild the room from `game_commands` when either player reconnects; idle rooms are unloaded after N minutes
☐ Keep every room in memory until it ends
☐ Snapshot state to the DB periodically

**Answer:**

### T5.3 How do lobby notifications reach the browser?

☐ ★ One WebSocket per logged-in user (`/ws/notify`)
☐ Server-Sent Events
☐ Polling

**Answer:**

### T5.4 Which HTTP/WebSocket library does the server use?

☐ `http.zig` + `websocket.zig` behind our own thin wrapper
☐ Zig std only
☐ Decide after a spike with the pinned Zig version

**Answer:**

### T5.5 Which Zig version is pinned?

**Answer:**

---

## T6. Game screen UX (session 7)

### T6.1 Which devices must work in v1?

☐ ★ Desktop browser (mouse + keyboard) only
☐ Desktop + tablet (touch)
☐ Desktop + tablet + phone

**Answer:**

### T6.2 What does one activation look like on screen?

_Write the steps. Suggested: select unit → available actions appear around it → pick action → preview (reach, targets, dice counts) → confirm → animated result → defender choices if any._

**Answer:**

### T6.3 How does the player confirm an action?

☐ ★ Explicit Confirm button (or Enter) after a preview; nothing is sent until then
☐ Immediate on drop / click
☐ A setting

**Answer:**

### T6.4 How are dice shown?

☐ All results at once, grouped by success/fail
☐ Animated roll
☐ ★ Quick animation, skippable, with a setting for instant

**Answer:**

### T6.5 How are the player side panels built?

_Site doc: left column = player 1, right = player 2, toggle between units and cards._

☐ ★ Solid DOM components beside the canvas (text, tooltips, right-click popups are easier in DOM)
☐ Drawn on the canvas
☐ Mix

**Answer:**

### T6.6 Which board tools exist in v1?

Tick all that apply:
☐ Ruler (click-drag measuring)
☐ LoS toggle (show what a selected unit can see)
☐ Grid overlay
☐ Effect bubbles (aura / ability ranges)
☐ Deployment zones / zones of influence
☐ Engagement-range rings
☐ Other:

**Answer:**

### T6.7 How are pan and zoom handled?

☐ ★ Wheel to zoom, drag empty space to pan, a "fit table" button
☐ Fixed view, no zoom
☐ Mini-map plus zoom

**Answer:**

### T6.8 Keyboard shortcuts?

☐ ★ Yes: pass, confirm, cancel, cycle units, toggle tools
☐ No, mouse only in v1

**Answer:**

### T6.9 What controls does a replay viewer have?

Tick all that apply:
☐ Play / pause
☐ Step forward / back one action
☐ Jump to a round or phase
☐ Speed control
☐ Switch viewpoint (player 1 / player 2 / full)

**Answer:**

### T6.10 Board art: what is drawn?

☐ ★ Flat top-down shapes: coloured bases with unit icons/labels, terrain polygons with textures
☐ Top-down images of the miniatures
☐ Map background art, with terrain outlines on top

**Answer:**

### T6.11 How do players know whose turn it is when the tab is in the background?

☐ ★ Tab title + favicon change, optional sound
☐ Browser notifications
☐ Nothing

**Answer:**

---

## T7. Accounts and stored data (session 8)

### T7.1 Where do game logs live?

_Conflict found: the site doc says ".json files", ARCHITECTURE §10 says a `game_commands` table._

☐ ★ `game_commands` rows while the game runs; on finish, compact into one compressed JSON blob (the "file" the site doc meant), exportable as `.json`
☐ JSON files on disk
☐ DB rows only, forever

**Answer:**

### T7.2 Does the users table keep an email? ⇄ PRODUCT G1, G2

☐ Yes, required
☐ ★ Optional, used only for password reset
☐ No email

**Answer:**

### T7.3 If email is used, how is it sent?

☐ ★ A transactional email API with a free tier
☐ Our own SMTP
☐ No email in v1

**Answer:**

### T7.4 Which password hash?

☐ ★ Argon2id (std.crypto)
☐ bcrypt
☐ scrypt

**Answer:**

### T7.5 How does account deletion work? ⇄ PRODUCT G6

☐ ★ Delete personal fields and sessions; keep the user row as "deleted player" so finished games stay intact
☐ Hard delete including games
☐ Not in v1

**Answer:**

---

## T8. Architecture re-check (session 9)

_Re-test v0.1 against the answers above._

### T8.1 Is Zig the right language for the server, not just the engine?

_Why this matters: the engine must be Zig (one implementation, native + wasm). The server could be anything that links the engine. You're a senior web engineer with some Zig experience._

☐ ★ Zig for both (one language, one binary, direct engine calls)
☐ Zig engine as a C library, server in Go
☐ Zig engine as wasm/native addon, server in TypeScript (Bun/Node)
☐ Decide after a server spike in Zig (auth + one WS room)

**Answer:**

### T8.2 Is the wasm boundary JSON?

☐ ★ JSON byte buffers now; binary only if profiling says so
☐ A compact binary format from day one
☐ Shared memory with fixed structs

**Answer:**

### T8.3 Is blue/green worth it at friends-and-community scale?

☐ Yes, as written in ARCHITECTURE §11.1
☐ ★ Not at first: deploy between game nights; add blue/green when games are running around the clock
☐ Only "finish running games, then restart"

**Answer:**

### T8.4 Is the first host Tailscale on a dev machine, or straight to the VM?

☐ ★ Tailscale for the first playtests (ARCHITECTURE §11.3), VM when people play without you
☐ Straight to the VM
☐ Both from day one

**Answer:**

### T8.5 Is Solid still the frontend choice?

☐ ★ Yes
☐ Another framework (React / Svelte / Vue)
☐ Plain TS + canvas, minimal DOM

**Answer:**

### T8.6 Does the build order in ARCHITECTURE §15 still hold, given the first playtest target? ⇄ PRODUCT A1

☐ ★ Yes: engine geometry → wasm demo → game loop → server → lists/lobby → playtest
☐ Change it (write the new order):

**Answer:**

### T8.7 What does CI run?

Tick all that apply:
☐ Engine tests (native)
☐ Engine wasm build
☐ Server build + tests
☐ Web typecheck + build
☐ Data schema validation
☐ A replay test (old game logs must still replay)

**Answer:**

---

## Anything else?

Decisions not covered above, open risks, spikes to run before committing.

**Answer:**
