# PRODUCT.md — StarCraft TMG Online

Status: **agreed v1 product baseline** (2026-12-07). This file says what the product must do and how the game behaves online. How it's built: [`ARCHITECTURE.md`](../../ARCHITECTURE.md). Why it's built that way: [`docs/adr/`](../adr/).

The ids (A1, C2, …) are stable: `ARCHITECTURE.md` and the ADRs cite them. Change a statement here when the product lead changes their mind.

---

## Who and what

- A web app where players build army lists and play full games of *StarCraft: Tabletop Miniature Game* against each other, with a rules engine enforcing every rule. Feature source: [`site-document.docx`](site-document.docx).
- **Everything in the site document is v1.** v1 ships the full, current game.
- **Audience:** friends and the local community; might expand later. Expected 10–50 players in the first 3 months (A4).
- **Team:** two people. The lead engineer (senior web engineer, some Zig) and the product/game lead (about 40 hours a week, A3).
- **No date:** ship when it's good (A2).
- **Legal/IP:** out of scope for now (risk noted in `ARCHITECTURE.md` §17).

## A. Scope and the first playtest

- **A1.** First playtest: a few friends, real accounts and the list builder, open tables only (no matchmaking). Desktop.
- **A5.** If v1 runs late, cut in this order (first cut → kept longest): Discord login, replays, achievements, player icons, Closed Lists, game helpers, matchmaking. Not cuttable: building lists and checking their legality.

## B. Game content

- **B1.** Almost all abilities reuse shared keywords (PIERCE, HIDDEN, …); one-off abilities are rare.
- **B2.** The weirdest abilities, used as engine stress tests:
  - **Marauder, Concussive Shells:** when an enemy charges a friendly unit within 8", that enemy gets a Speed debuff. Weird because it fires during the enemy's turn, and even when another unit is the target.
  - **Stukov, Admiral of the Infested:** target an enemy unit within 8" with the INFESTATION status; it counts as activated this phase and loses INFESTATION. Then you may pick a non-unique friendly unit with the Infested combat tag within 8" of that enemy and remove its activation marker. Weird because it checks conditions on several units, measures range twice, and goes from enemy to ally.
  - **Siege Tank, Coordinated Strike:** target a friendly non-engaged unit (no LoS needed). This round, when the tank resolves a Shock Cannon ranged attack, it may ignore the weapon's Range and target an enemy within 8" of and visible to a model of the selected unit, treating that model as the acting model. Weird because range is checked from a model that isn't the attacker.
- **B3.** Official content changes often: a new unit every 2–3 months, FAQ and points updates twice a year.
- **B4.** The site follows official changes within days.
- **B5.** Official content only, no homebrew. (Special official units such as the Tauren Marine can be allowed per Open Table, F2.)
- **B6.** Engagement Scales in v1: Skirmish and Standard. Standard is played most; Skirmish is how new players learn. Grand Offensive is not in v1.
- **B7.** Data is checked by the product lead (a review page per faction) and by testers while playing (a "report a data error" link on every unit card).

## C. Rules enforcement

- **C1.** The engine is final. If it gets a rule wrong in a live game, players report the bug and play on. The point is rules enforcement without players fighting over it; the occasional error is the accepted price.
- **C2.** Every action needs Confirm. Before Confirm a player can back out and choose another action; after Confirm it's done.
- **C3.** When a rule is ambiguous and the FAQ doesn't cover it, the engineer picks the simplest ruling and the product lead reviews it. Rulings are recorded in `RULINGS.md`.
- **C4.** An optional reaction is offered only when one can actually be triggered and paid for. No asking every time: there's no bluffing in an open-information game.
- **C5.** When a player must choose (e.g. casualties), the engine picks a default by the rules, and the defending player confirms it or picks another eligible option.
- **C6.** A game finishes under the rules version it started with, even after an FAQ update.

## D. The board and maps

- **D1.** Models of other units, friendly ones included, are obstacles (gap rules apply). Models of the same unit can pass through each other. (The site document's "move through allied units" is wrong.)
- **D2.** We design our own fixed maps.
- **D3.** 1–3 maps in v1.
- **D4.** Anyone can measure anything at any time with the ruler tool.
- **D5.** Top-down 2D board. Elevated terrain is drawn with ramps.

## E. Hidden information and fairness

- **E1.** Nothing is hidden: everything is public in this game.
- **E2.** Open Lists by default; Closed Lists is a table option (it hides only the undeployed roster).
- **E3.** No dice verification; the server is trusted. (Left blank by product; engineering default, [ADR-0007](../adr/0007-dice-seeded-prng-trusted-server.md).)
- **E4.** Spectators see all public information, which is everything.

## F. Getting into a game

- **F1.** "Find a match" lets a player choose: Engagement Scale, clock length, casual or ranked.
- **F2.** An Open Table can also set: a specific map, a specific mission and deployment (skipping the draft), a custom points limit, a password or invite only, no clock or a custom clock, saving and continuing later, and special units (e.g. Tauren Marine). Any custom rule makes the game unranked.
- **F3.** Mission and deployment: the rulebook Draft in matchmaking games; any method (draft, random, creator picks) in custom tables.
- **F4.** Chess clock: total time per player.
- **F5.** When a player's clock runs out, they get 30 extra seconds per activation.
- **F6.** Disconnect in matchmaking: wait 3 minutes if the game is under 5 minutes old, 5 minutes if under 20, otherwise 8. Then the opponent chooses: claim the win or keep waiting.
- **F7.** Any player can save the current game. Later, a lobby opens starting from that state, with the same opponent or another player. A resumed game is always unranked.
- **F8.** A player can concede at any time; it counts as a loss.
- **F9.** A player's record shows wins/losses, wins/losses per faction, and a rating for matchmaking games only.
- **F10.** Free-text chat with report and mute buttons.
- **F11.** A player can edit their list after joining a table, until both players confirm.

## G. Accounts, achievements and replays

- **G1.** Sign up with username + password + email, or with Discord.
- **G2.** Forgotten password: reset link by email, or log in with Discord.
- **G3.** Achievements:
  - Only ranked games count. Each achievement has three ranks: bronze, silver, gold. After gold, progress keeps counting but awards nothing more.
  - **"<Subfaction> Master":** win 5 / 10 / 50 games with a subfaction (e.g. Terran Armed Forces). 10 wins unlocks that subfaction's profile icon. 10 wins with 3 different subfactions unlocks the random-logo icon.
  - **"Eyes on the Prize":** win 1 / 3 / 5 games scoring more VP than the opponent from missions but less from destroyed supply.
  - **"Cold is the Void"** (gold only): win a game with no units on the battlefield or in reserve at the end.
  - More will be added later.
- **G4.** 20+ player icons, made by the product lead.
- **G5.** Replays are public and listed on profiles.
- **G6.** Players can delete their account and data; finished games stay as they were (the username is kept and shown as "Deleted account").
- **G7.** No admin tools in v1. Bans, renames and result fixes are done by hand in the database.

---

## Open questions

For the product lead. Each has the default the engineer builds if there's no answer. Write the answer under it.

### 1. Default clock length per Engagement Scale

From F4. Custom tables can still change it (F2).
Default: **Skirmish 45 min per player, Standard 90 min per player.**

**Answer:**

### 2. What happens when the extra 30 seconds run out?

From F5. Default: the game decides for them and play continues. Their activation: **Hold** (pass). An optional reaction: **declined**. A choice such as casualties: **the suggested default** (C5). A draft pick: **the first option**.

**Answer:**

### 3. Review ruling R-001 (auto-coherency casualties)

From C3. When a unit moves, any model that "cannot find a legal position" is removed as a casualty. The game checks this **one model at a time, given where the other models already stand**; it doesn't try every arrangement of the whole unit. It tries three placement orders before giving up, and players can always place models by hand.

**Answer (ok / change):**

### 4. Saving a ranked (matchmaking) game

From F7. The risk: a player who is losing a ranked game saves it, then resumes it with a friend who lets them win. Already decided: a resumed game is always unranked. What happens to the original ranked game?

- **a)** Saving isn't allowed in ranked games (only concede or play on)
- **b)** Saving is allowed, but the player who saves takes a ranked loss
- **c)** Saving needs both players to agree, and the ranked game ends with no result
- **d)** Other

Default: **c**.

**Answer:**

### 5. Screen flow and game-screen behaviour (review)

The defaults below are the simplest that fit the answers above. Mark any to change.

| # | Topic | Default |
|---|---|---|
| 5a | One activation | Tap a unit → action bar with its legal actions → preview (reach, targets, dice counts) → **Confirm** or Cancel → result animates → opponent prompt if they must decide (default pre-selected) |
| 5b | Confirming | Explicit Confirm button (Enter on desktop); nothing happens before it (C2) |
| 5c | Dice | Quick roll animation, tap to skip, setting for instant |
| 5d | Board tools | The design's five: Ruler, Line of sight, Grid, Effect bubbles, Starting zone of influence. Always shown |
| 5e | Keyboard (desktop) | Ruler Tab, LoS S, Grid G, Effects E, Zones Z; Enter confirm, Esc cancel, Space pass, Q/E cycle units. Every key also has a button |
| 5f | Replay controls | Play/pause, step one action back/forward, jump to round, speed. No viewpoint switch |
| 5g | Board art | Flat top-down: coloured bases with unit icon and name, textured terrain polygons, ramps drawn as ramps (D5) |
| 5h | Your turn in a background tab | Tab title and favicon change, optional sound |

**Answer (ok / list changes):**

### 6. Which factions for the first playtest?

From A1. Every unit and card is entered and checked by hand, so doing every faction before the first playtest could take longer than the code. Default: **the two factions the first testers play.** Please name them (and subfactions if it matters).

**Answer:**
