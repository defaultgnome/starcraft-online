# Hidden information through one per-player `view()`

Superseded in part by [ADR-0031](0031-no-save-resume-or-play-on.md) and [ADR-0032](0032-lists-are-always-open.md).

The only secret in the game is the opponent's undeployed roster under Closed Lists (PRODUCT E1, E2). `view(state, player)` replaces it with a count. Events are not redacted: the engine never emits one that names a hidden Unit (asserted), except those that reveal it, `unit_deployed` and `unit_revealed`. Both carry the full unit. A hidden Unit is revealed when it is deployed, named as a target, named to activate next (R-170), or uses an ability from Reserves, and at the latest as the game ends. Everything else is full state. One narrow filter at the server boundary lets the browser hold the whole (visible) state and run the same wasm as the server.

## Consequences

- The state hash ([ADR-0006](0006-small-events-and-state-hash.md)) is the hash of the player's view.
- Browser queries run on the view. Whether an opponent's undeployed unit can react is decided on the server only.
- Spectators get the view with both rosters hidden; replays show everything after the game.

## Amendment: abilities used in Reserves

A Unit in Reserves may use an ability that says it works there (Raiders Roll). Under Closed Lists the engine first emits `unit_revealed` for it, with `Unit.revealed` set, so the events of the use may name it. From then on the Unit is no longer hidden, though it is still in Reserves.

## Amendment: tables, resumes and exports

The table option `closed_lists` sets `Setup.roster`. A resumed Closed Lists table seats only the saved game's other player, and a Closed Lists saved game is resumed at most once. A Closed Lists game lost on time is not exported until its play-on has ended.
