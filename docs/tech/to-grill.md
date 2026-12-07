# docs/tech/to-grill.md — Grilling sessions

Topics to stress-test before building. Ordered so that later sessions depend on answers from earlier ones.
Sources: `docs/product/site-document.docx`, `ARCHITECTURE.md`, `docs/rules/tmg-rules.md`, `docs/rules/tmg-faq.md`.

Recommended order: **1 first** (it can shrink 6–8), then **2 → 3 → 4** (where the real risk is).

---

## 1. Product scope, audience and legal standing *(gates everything)*

- Who is this for: your friend group, a local community, or the public? Decides whether Discord login, matchmaking and achievements are needed in v1, or ever.
- What's the smallest thing you'd call a playtest? Two players, one fixed list each, one map?
- IP: StarCraft is Blizzard's and the rules/cards are Archon's. The site doc doesn't mention this at all, and the answer changes what you can host publicly.
- Who is the team (people, hours a week, Zig experience) and what's the timeline?

**Kick-start answers (2026-12-06):**
- Everything listed in the site doc and ARCHITECTURE.md is v1.
- Audience: friends and the local community. Might expand later.
- Legal/IP: out of scope, don't worry about it.
- Team of two: the lead engineer (senior web engineer, some Zig experience) and a product/game person.
- Still open: hours a week, timeline, what counts as the first playtest.

## 2. Game content and data

- The rulebook has the core rules but no unit cards, tactical cards, missions, deployments or maps. Who enters that data, in what format, and how is it checked?
- Which factions and point scales are in v1?
- Card abilities: pure data, a small rules DSL, or Zig code for each card? This is the biggest hidden cost in the engine.

**Kick-start answers (2026-12-06):**
- v1 ships the full, up-to-date game: every faction, unit, card, mission and map.
- The lead engineer provides the data. Format not decided yet.
- Leaning: every unit, card and ability is a **pure data block** that the engine knows how to process. No DSL, no per-card Zig code.
- **Question for this session:** is pure data enough? How do comparable platforms (digital card/miniature game engines, rules implementations, etc.) handle card abilities: pure data, data plus effect primitives, a scripting DSL, or code for each card? Where does pure data break down (unique abilities, odd timing windows, abilities that change other rules)?

## 3. Rules engine fidelity and adjudication

- The doc promises "a full rules engine runs every match." What happens when the engine is wrong or a rule is ambiguous? Undo, a "both players agree to override" option, or nothing?
- Timing windows and reactions: when exactly does play stop to offer the opponent a choice?
- How strict is the engine about rules players handle loosely at a real table (e.g. measuring to the millimetre)?
- FAQ churn and engine versioning in games that are still running.

## 4. Board geometry and model placement *(riskiest technical area, ARCHITECTURE §14)*

- How does a player actually move 9 models? Drag only the leading model and let auto-coherency place the rest, or drag every model?
- Terrain: does it have height, how does it block LoS, how do area terrain and flyers work? What does a map file contain?
- True LoS or an abstraction?
- The doc's QoL rule says you can "move through allied units". Does that match the rulebook? Is the pathfinding highlight rules-accurate or only a hint?

## 5. Hidden information, trust and fairness

- **Conflicts with ARCHITECTURE §7:** the client keeps a full copy of the state and applies the same events, but the game has Hidden/Burrowed units, reserves and possibly secret lists or cards. Either the server filters state for each player, or the client can see everything.
- When are lists revealed to the opponent?
- Can a player prove the dice were fair (seed commitment)?

## 6. Game lifecycle and multiplayer flow

- Which matchmaking settings exist, and which table settings make a game "custom"?
- List submission: can you change lists between games? What happens if a list becomes invalid after an errata?
- Clocks, timeouts, disconnects, abandonment, concede, rematch.
- Do players get chat? If so, who moderates it?
- What does "record (win/loss)" mean: a raw count or a rating?

## 7. Game screen UX

- The two side columns, the top bar, and the tools (ruler, LoS, grid, effect bubbles).
- The flow of one activation: select → preview → confirm → see dice → defender choices. Can you take a move back before you confirm it?
- Desktop only, or does it need to work on tablets and phones?

## 8. Accounts, progression and data *(short)*

- Achievements list and icon unlocks, password reset (the doc stores no email but the schema has one), Discord linking, GDPR and account deletion.
- Replays: the doc says ".json files" and the architecture says DB rows. Settle it.

## 9. Architecture re-check *(short, since v0.1 is already agreed)*

- Re-test the decisions against the answers above: Zig for the server and not only the engine, the wasm boundary, the server-authoritative model with hidden info, blue/green deploys at playtest scale.

---

## Conflicts already found between the two documents

- [ ] Hidden information vs. "the client applies the same events to its own copy of the state" (ARCHITECTURE §7).
- [ ] Replays stored as JSON files (doc) vs. a `game_commands` table (ARCHITECTURE §10).
- [ ] Users have no email in the doc but do in the schema.
- [ ] "Move through allied units" may not match what the rules allow.
- [ ] The doc never mentions IP, game content entry, or adjudication of disputes.

## Progress

| # | Session | Status |
|---|---|---|
| 1 | Product scope, audience, legal | todo |
| 2 | Game content and data | in progress (tech side: see `docs/tech/grill-log.md`) |
| 3 | Rules engine fidelity and adjudication | todo |
| 4 | Board geometry and model placement | todo |
| 5 | Hidden information, trust, fairness | todo |
| 6 | Game lifecycle and multiplayer flow | todo |
| 7 | Game screen UX | todo |
| 8 | Accounts, progression, data | todo |
| 9 | Architecture re-check | todo |
