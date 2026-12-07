# The clock lives in the server room, not the engine

The room enforces each player's chess clock with an injected clock; the browser only displays it. It runs for whoever is on top of the decision stack, reaction windows included. When it reaches zero, that player loses (PRODUCT F5): the room records the result, as for a concession, and the pending decision stays as it was, so both players can agree to play on untimed without changing the result. The engine never decides for a player on time. Keeping wall-clock time out of the engine keeps it deterministic and replayable.

## Consequences

- Each `game_commands` row stores a server timestamp, so the clock is recalculated on rebuild.
- A graceful shutdown logs `clock_pause` / `clock_resume` (the engine ignores them); a crash still charges the gap to the player on top (accepted).
