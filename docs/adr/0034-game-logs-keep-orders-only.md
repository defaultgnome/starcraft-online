# Game logs keep the orders only

A `game_commands` row is the command alone (#86). Rebuilds and replays run `step` again from the stored Setup and seed. A rebuild checks only that each command is still accepted. Migration `0005` emptied the stored events; the `events_json` column is always `'[]'` and is dropped next release (expand, then contract).

Supersedes the events that [ADR-0020](0020-game-commands-kept-forever.md) kept in each row, and the check of a replay against stored events in [ADR-0029](0029-seed-exported-after-game-ends.md).

## Consequences

- Pre-release exception: a rules change can break a replay under a week old, or the rebuild of a live game.
- A rules change that still accepts a command but rolls or resolves it differently is no longer caught at rebuild. The replay corpus in CI is what catches rules drift.
- Logs are much smaller, and `export.json` carries commands without events.
