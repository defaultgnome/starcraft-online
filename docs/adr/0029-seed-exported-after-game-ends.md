# The seed stays on the server during a game and is exported once it is finished

Superseded in part by [ADR-0031](0031-no-save-resume-or-play-on.md) and [ADR-0034](0034-game-logs-keep-orders-only.md).

The seed and PRNG state never leave the server while a game is in progress (`view()` strips them, and `export.json` refuses an unfinished game). Once a game is finished, `GET /api/games/:id/export.json` includes its seed, as lowercase hex, so anyone can replay the game from `(setup, seed, rules_version, commands)` and check it. A finished game has no rolls left to predict, so the seed gives nothing away, and it makes replays verifiable. This narrows ADR-0007, which kept the seed server-only for good. A game lost on time is exported without its seed, because play-on would roll more dice from it, until both players did play on and that play has ended.

Condition: an exported seed predicts no other dice. Every new game's seed comes from `std.crypto.random` and is never derived from another seed, a user, or a counter. The one reuse is a resumed game (below), whose chain is never exported with a seed. If a seed could otherwise be reused or derived, this decision no longer holds.

A resumed game ([ADR-0014](0014-rebuild-from-commands.md)) goes on with its parent's seed, so a game with a parent or a child is exported without one.

## Considered options

- **Never export the seed (ADR-0007 as written).** Replays could be shown but not independently re-run and checked against the stored events.
- **Commit/reveal verifiable dice.** Still more protocol and UI than a trusted-server game needs; exporting the seed after the game gives the checking without it.
