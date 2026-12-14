# Games rebuild from their command log; saves resume as child games

Superseded in part by [ADR-0031](0031-no-save-resume-or-play-on.md).

Room state is never snapshotted. After a restart or reconnect, a room is rebuilt by re-running its `game_commands`; a room nobody follows unloads after 30 idle minutes, and a timed game that ran out while unloaded records its loss on time, dated when the clock hit zero, when it loads again (a clock that hit zero in the last second before a shutdown is dated at the resume instead). Saving (PRODUCT F7) marks a game `saved`; resuming creates a new game with `parent_game_id` and `parent_seq`, the same `rules_version` and locked lists, rebuilt from the parent's commands up to `parent_seq` and then its own. The PRNG continues. One recovery path covers restarts, crashes, deploys and, later, moving rooms to another host.

## Considered options

- **A snapshot format.** A second representation of game state to version forever.

## Consequences

- A resumed game is always unranked. Saving a ranked game needs both players and ends it with no result.
- Deploys can restart at any time ([ADR-0015](0015-plain-restart-deploys.md)).
- **Accepted, may revisit:** a save can be resumed any number of times with the same dice, so a host can scout upcoming rolls with a second account. Resumed games are always unranked, so this costs fairness only in casual play. Anyone with the invite can also take the opponent's side of a resumed table, including when the original game was saved alone, except under Closed Lists ([ADR-0012](0012-hidden-info-per-player-view.md)). If either bothers us, re-roll the seed on resume or limit resumes per save.
