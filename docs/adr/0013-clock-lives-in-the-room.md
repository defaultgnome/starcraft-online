# The clock lives in the server room, not the engine

The room enforces each player's chess clock with an injected clock; the browser only displays it. It runs for whoever is on top of the decision stack, reaction windows included. When the main clock and then the 30s grace (PRODUCT F5) run out, the room logs a `timeout` command and the engine resolves it deterministically: activation → Hold, reaction → decline, choice → default, draft → first option. Keeping wall-clock time out of the engine keeps it deterministic and replayable.

## Consequences

- Each `game_commands` row stores a server timestamp, so the clock is recalculated on rebuild.
- A graceful shutdown logs `clock_pause` / `clock_resume` (the engine ignores them); a crash still charges the gap to the player on top (accepted).
