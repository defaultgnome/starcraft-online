# Replays are deleted a week after the game ends

A game's command log is deleted 7 days after the game ends (#86); an abandoned game counts from its last command. Only the log goes: the game row, Setup, seed, lists, result and score stay. Games resumed from one another rebuild from each other's rows, so they are deleted together, once every one of them is over and a week old.

The server's ticker does it, on its first round after start and then hourly. `games.replay_purged_at` marks a game whose log is gone: its export and replay answer 404, no room loads for it, and `/game/:id` shows the final score.

Supersedes [ADR-0020](0020-game-commands-kept-forever.md).

## Consequences

- The first deploy deletes every replay older than a week. No backup is taken for it; only the nightly backups still hold them, until they age out.
- SQLite reuses the freed pages but does not shrink the file.
- Download match (`export.json`) is the only way to keep a game.
