# Games rebuild from their command log; saves resume as child games

Room state is never snapshotted. After a restart or reconnect, a room is rebuilt by re-running its `game_commands`; idle rooms unload after 30 minutes. Saving (PRODUCT F7) marks a game `saved`; resuming creates a new game with `parent_game_id` and `parent_seq`, the same `rules_version` and locked lists, rebuilt from the parent's commands up to `parent_seq` and then its own. The PRNG continues. One recovery path covers restarts, crashes, deploys and, later, moving rooms to another host.

## Considered options

- **A snapshot format.** A second representation of game state to version forever.

## Consequences

- A resumed game is always unranked. What saving does to the original ranked game is an open product question.
- Deploys can restart at any time ([ADR-0015](0015-plain-restart-deploys.md)).
