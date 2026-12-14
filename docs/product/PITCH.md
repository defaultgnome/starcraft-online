# PITCH.md — StarCraft TMG Online

The original pitch: what the site is and how a game feels, as the product lead first described it. Rewritten from the site document (`site-document.docx`, in git history).

Later decisions refine parts of it. Where they do, a **→** note points to [`PRODUCT.md`](PRODUCT.md) or an [ADR](../adr/). Exact game rules: [`docs/rules/`](../rules/).

---

## Overview

A web app where you build army lists and play games of *StarCraft: Tabletop Miniature Game*. A full rules engine runs every match, and there's nothing to install.

## Users

For every user we keep:

- name and password
- player icon
- game history (game ids only; the games themselves are stored once, elsewhere)
- record (wins/losses)
- achievements
- settings

A user can link their Discord account and log in with it, since that's an expected modern convenience.

→ Accounts also have an email for password resets (PRODUCT G1, G2). The record also shows results per faction and a ranked rating (F9).

### Player icon

A player picks their icon from a fixed set. Some icons have unlock criteria, such as achievements.

→ Icon count and achievement list: PRODUCT G3, G4.

## Play tab

Where a user finds an opponent. There are three ways in:

- **Find a match:** pick settings from a fixed list; the matchmaker finds someone with the same preferences and puts you both in a lobby.
- **Tables:** browse open tables (a table is a game lobby) and join one.
- **Open Table:** open your own table with non-standard settings for a custom game.

→ Matchmaking and Open Table options: PRODUCT F1, F2.

## Setting up a game

1. **Lists.** When two players are at a table, each submits a valid list (a roster of units and ability cards). It's checked against the table's settings.
2. **Map.** The map (background plus terrain) is picked at random, unless the table creator chose one.
3. **Deployment and missions.** Deployment edges and mission markers are picked as the game rules say.
4. **First player** is decided by the game rules.

## Game structure

Players alternate activations, one unit at a time, until both have passed or have no legal unit left to activate. Then the game moves to the next phase. When all four phases are done, the next round starts.

### 1. Movement phase

Units reposition, arrive from reserves or retreat from melee. An activated unit does one of these:

- **Deploy:** bring a unit in from Reserves. It must end in coherency and outside Engagement Range.
- **Move:** pick a Leading Model, move it up to the unit's Speed (it must change position), then place the other models in coherency. A normal move can't enter Engagement Range.
- **Disengage:** an Engaged unit moves away using normal Move rules. Every model must end outside Engagement Range of all enemies; models that can't are destroyed, and if the Leading Model can't escape, the Disengage fails and the Leading Model is removed. A unit that Disengaged can't make a Ranged Attack or Charge in that round's Assault phase, unless its Current Supply exceeds the combined Supply of the enemies it was engaged with.
- **Hold:** stay in place. Or **Pass** if you're done activating units this phase; the first player to pass gets the First Player Marker for the next phase.
- **Abilities:** use any unit or tactical abilities tagged for this phase. A unit can use as many as it can pay for, but never two abilities with the same name.

### 2. Assault phase

Units shoot, charge into close combat or reposition again. Units still in Reserves can't act. An activated unit does one of these:

- **Ranged Attack:** fire the weapons in the unit's Assault-phase profile at valid targets matching each weapon's Target tag (Ground, Flying or All). Unengaged units can't shoot into melee; Engaged units can only shoot enemies they're engaged with.
- **Charge:** an Unengaged Ground unit declares Ground targets and moves up to Speed + 1D6". The Leading Model must be able to end within Engagement Range of every declared target, or the charge fails and the unit doesn't move. A successful charge triggers Impact hits if the unit has them.
- **Run:** a normal Move (can't enter Engagement Range).
- **Hold:** stay in place, or Pass.
- **Abilities:** use abilities tagged for this phase.

### 3. Combat phase

Close-quarters melee. Unengaged units can't act; every Engaged unit must activate, and resolves in order:

1. **Close Ranks** (optional): the Leading Model may move up to 3", ending closer to enemies it's already engaged with; the rest of the unit resets into coherency without engaging new enemies.
2. **Close Combat Attack:** models within 1" of an enemy (the Fighting Rank) plus friendly models touching a Fighting Rank model (the Supporting Rank) attack with the unit's Combat-phase weapons.
3. **Abilities:** use abilities tagged for this phase.

### 4. Scoring & Cleanup phase

No unit activations. Both players resolve the end of the round in order:

1. **Contest and control markers:** check which units contest each Mission Marker (unit coherency counts) to decide control.
2. **Score Victory Points** from controlled markers and Mission Card objectives, then check whether the game ends.
3. **Round-end effects:** resolve abilities and mission rules that trigger at the end of the round.
4. **Cleanup and refresh:** remove temporary tokens and activation markers, refresh exhausted Tactical and Technology cards, and leave persistent statuses in play (Burrowed, Siege Mode, Hidden, Sticky Control markers, …).

## Game screen

A big map in the middle, with:

- **Top centre:** current phase and round, the round's maximum supply, both players' victory points, and the active player's name highlighted.
- **Left toolbar:** the tools enabled in settings: ruler (turns the pointer into a ruler), toggle line of sight, toggle grid, toggle effect bubbles (effects that cover a range), and the starting player's zone of influence.
- **Side columns:** player 1 on the left, player 2 on the right. A button switches each column between **cards** and **units**.

**Each card shows:** name, status (ready/exhausted), resource (BM for Zerg, CP for Terran, PE for Protoss) and ability names. Right-clicking an ability opens its full description.

**Units are grouped by where they are:** Deployed (on the board), Reserves, Destroyed. Each unit shows: name, model count (current/maximum, e.g. 8/9), supply, and upgrade names. Hovering an upgrade shows its description; right-clicking the unit opens its full stat card.

→ The game screen must also work on phones and tablets, touch first, so hover and right-click each get a tap equivalent (ADR-0025). Toolbar and keys: PRODUCT H4, H5.

## Game data

Every action by both players is recorded, so a game can be replayed later, and a desync between players can be traced.

→ Stored as command and event rows in the database, with a JSON export on request, rather than as `.json` files (ADR-0020); kept for a week after the game (ADR-0032).

## Quality of life

- **Action ring:** selecting a unit shows every action it can take around it.
- **Move highlight:** when a unit is selected to move, every spot it can reach is highlighted, with paths going around terrain and enemy units.
  → Models of other friendly units are obstacles too; only models of the same unit pass through each other (PRODUCT D1, ADR-0010).
- **Automatic coherency:** after moving, the player can place some or all models by hand, then press "put in coherency" to place the rest legally (ADR-0011).
- **Spread in range:** spread the models as far apart as possible while staying in coherency.
- **Shooting preview:** when choosing a weapon in the Assault phase, every enemy unit that can legally be shot is highlighted, with the number of dice shown over it. For example, if only 1 Marine with a C-14 rifle can see the target, it shows 2 dice; if 6 Marines can see it and are in range, it shows 12.
