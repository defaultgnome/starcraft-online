# The clock lives in the server room, not the engine

Superseded in part by [ADR-0031](0031-no-save-resume-or-play-on.md).

The room enforces each player's chess clock with an injected clock; the browser only displays it. It runs for whoever is on top of the decision stack, reaction windows included. When it reaches zero, that player loses (PRODUCT F5): the room records the result, as for a concession, and the pending decision stays as it was, so both players can agree to play on untimed without changing the result. The engine never decides for a player on time. Keeping wall-clock time out of the engine keeps it deterministic and replayable.

## Consequences

- Each `game_commands` row stores a server timestamp, so the clock is recalculated on rebuild.
- A graceful shutdown logs `clock_pause` / `clock_resume` (the engine ignores them); a crash still charges the gap to the player on top (accepted).
- An unloaded room logs no `clock_pause` at shutdown, so downtime is charged to an abandoned game's player on top (accepted).

## Amendment

The command log also holds room entries (`flag`, `play_on`, `save`, `save_withdraw`, `clock_pause`, `clock_resume`, `review_ok`, `review_end`), so the result, the agreement and the pauses survive a rebuild. While a game plays on, its status is `live` again, so `export.json` keeps the seed secret as long as dice are rolled (ADR-0029); the recorded result does not change. Between Rounds the room holds commands back for the score review (75.24) and no clock runs: the room owns wall time, so the engine knows nothing of it.
