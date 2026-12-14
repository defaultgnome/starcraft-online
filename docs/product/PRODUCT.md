# PRODUCT.md — StarCraft TMG Online

Status: **agreed v1 product baseline** (2026-12-07, updated 2026-12-08). This file says what the product must do and how the game behaves online. How it's built: [`ARCHITECTURE.md`](../../ARCHITECTURE.md). Why it's built that way: [`docs/adr/`](../adr/).

The ids (A1, C2, …) are stable: `ARCHITECTURE.md` and the ADRs cite them. Change a statement here when the product lead changes their mind.

---

## Who and what

- A web app where players build army lists and play full games of *StarCraft: Tabletop Miniature Game* against each other, with a rules engine enforcing every rule. Feature source: [`PITCH.md`](PITCH.md).
- **Everything in the pitch is v1.** v1 ships the full, current game.
- **Audience:** friends and the local community; might expand later. Expected 10–50 players in the first 3 months (A4).
- **Team:** two people. The lead engineer (senior web engineer, some Zig) and the product/game lead (about 40 hours a week, A3).
- **No date:** ship when it's good (A2).
- **Legal/IP:** out of scope for now (risk noted in `ARCHITECTURE.md` §17).

## A. Scope and the first playtest

- **A1.** First playtest: a few friends, real accounts and the list builder, open tables only (no matchmaking). Desktop.
- **A6.** First playtest content, wave 1 units only: Terran **Raynor's Raiders** against Protoss **Khalai**.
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
- **C3.** When a rule is ambiguous and the FAQ doesn't cover it, the engineer picks the simplest ruling and the product lead reviews it. Rulings are recorded in `RULINGS.md`. Reviewed and accepted: R-001 (a model's "no legal position" is judged one model at a time, given where the others stand; auto-coherency tries three placement orders, and players can always place by hand).
- **C4.** An optional reaction is offered only when one can actually be triggered and paid for. No asking every time: there's no bluffing in an open-information game.
- **C5.** When a player must choose (e.g. casualties), the engine picks a default by the rules, and the defending player confirms it or picks another eligible option. Except the Colour: none is pre-selected, and its default applies only on timeout.
- **C6.** A game finishes under the rules version it started with, even after an FAQ update.
- **C7.** Losing models to coherency is rarely on purpose, so every time a move would remove models that way, a pop-up says so before it happens. That includes auto-coherency failing to place every model after its three tries.

## D. The board and maps

- **D1.** Models of other units, friendly ones included, are obstacles (gap rules apply). Models of the same unit can pass through each other. (The pitch's "move through allied units" is wrong.)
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
- **F4.** Chess clock: total time per player. Default: **45 min** for Skirmish, **90 min** for Standard; custom tables can change it (F2).
- **F5.** A player whose clock runs out loses. There is no extra time. If both players then agree, they may play the game on; that does not change the result.
- **F6.** Disconnect in matchmaking: wait 3 minutes if the game is under 5 minutes old, 5 minutes if under 20, otherwise 8. Then the opponent chooses: claim the win or keep waiting.
  - Gap: not built yet (no disconnect timers, no claim win).
- **F7.** Any player can save the current game. Later, a lobby opens starting from that state, with the same opponent or another player. A resumed game is always unranked. Saving a ranked game needs both players to agree, and the ranked game then ends with no result.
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

## H. The game screen

- **H1.** One activation: tap a unit → action bar with its legal actions → preview (reach, targets, dice counts) → **Confirm** or Cancel → result animates → opponent prompt if they must decide (default pre-selected; no Colour is, its default applies only on timeout).
- **H2.** Nothing happens before the explicit Confirm button (Enter on desktop) (C2).
- **H3.** Dice: quick roll animation, tap to skip, setting for instant.
- **H4.** Board tools, always shown: Ruler, Line of sight, Grid. Effect bubbles and Starting zone of influence come later, once the board draws them.
- **H5.** Desktop keys: Ruler Tab, Line of sight S, Grid G; Enter confirm, Esc cancel, Space pass, Q/R cycle units. Every key also has a button.
- **H6.** Replay controls: step one action back or forward, jump to round, play/pause (auto-play advances one action every second), adjustable auto-play speed. No viewpoint switch.
- **H7.** Board art: flat top-down, coloured bases with unit icon and name, textured terrain polygons, ramps drawn as ramps (D5).
- **H8.** Your turn in a background tab: tab title and favicon change, optional sound.
