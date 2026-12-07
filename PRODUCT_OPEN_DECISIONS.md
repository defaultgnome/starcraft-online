# Open product decisions

**From:** Lead engineer, **To:** Product / game lead.

Questions that came up during the tech design and need your call. Each one has the default I'll build if I don't hear back. Write your answer under **Answer**.

---

## 1. Default clock length per Engagement Scale

*From F4 (chess clock per player). The table creator can still change it in custom tables (F2).*

Default if no answer: **Skirmish 45 min per player, Standard 90 min per player.**

**Answer:**

## 2. What happens when the extra 30 seconds run out?

*From F5: when a player's clock runs out, they get 30 seconds per activation. This covers the case where those 30 seconds also run out.*

Default if no answer: the game makes the choice for them and carries on:
- their activation: **Hold** (pass)
- an optional reaction: **declined**
- a choice such as casualties: **the game's suggested default** (C5)
- a draft pick: **the first option**

**Answer:**

## 3. Review ruling R-001 (auto-coherency casualties)

*From C3 (the engineer decides, you review).*

Rule: when a unit moves, any model that "cannot find a legal position" is removed as a casualty. The game checks this **one model at a time, given where the other models already stand**. It does not try every possible arrangement of the whole unit. It does try three placement orders before giving up, and players can always place models by hand.

**Answer (ok / change):**

## 4. Saving a ranked (matchmaking) game

*From F7: any player can save a game and later continue it, with the same or another player.*

The risk: a player who is losing a ranked game saves it, then resumes it with a friend who lets them win.

Already decided: **a resumed game is always unranked.**

What happens to the original ranked game when someone saves it?
- **a)** Saving is not allowed in ranked games (only concede or play on)
- **b)** Saving is allowed, but the player who saves gets a ranked loss
- **c)** Saving needs both players to agree, and the ranked game ends with no result
- **d)** Other:

Default if no answer: **c**.

**Answer:**

## 5. Screen flow and game-screen behaviour (review)

*These are screen decisions. I'll build the defaults below, which are the simplest that fit your earlier answers. Mark any you want changed.*

| # | Topic | Default I'll build |
|---|---|---|
| 5a | One activation | Tap a unit → action bar with its legal actions → preview (reach, targets, dice counts) → **Confirm** or Cancel → result animates → opponent prompt if they must decide (default pre-selected) |
| 5b | Confirming | Explicit Confirm button (Enter on desktop); nothing happens before it (C2) |
| 5c | Dice | Quick roll animation, tap to skip, setting for instant |
| 5d | Board tools | The five in the design: Ruler, Line of sight, Grid, Effect bubbles, Starting zone of influence. Always shown (not pinned in settings) |
| 5e | Keyboard (desktop) | Design keys: Ruler Tab, LoS S, Grid G, Effects E, Zones Z; plus Enter confirm, Esc cancel, Space pass, Q/E cycle units. Every key also has a button |
| 5f | Replay controls | Play/pause, step forward/back one action, jump to round, speed. No viewpoint switch (nothing hidden after the game) |
| 5g | Board art | Flat top-down: coloured bases with unit icon and name, textured terrain polygons, ramps drawn as ramps (D5) |
| 5h | Your turn in a background tab | Tab title and favicon change, optional sound |

**Answer (ok / list changes):**

## 6. Which factions for the first playtest?

*From A1 (first playtest: a few friends, real accounts, list builder, open tables).*

Every unit and card has to be entered and checked by hand. Doing all factions before the first playtest could take longer than writing the code, so I'd like to start with two.

Default if no answer: **the two factions the first testers play.** Please name them, and the subfactions if that matters.

**Answer:**
