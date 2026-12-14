# Game logs are kept forever as `game_commands` rows

Superseded by [ADR-0033](0033-replays-deleted-after-a-week.md) and [ADR-0034](0034-game-logs-keep-orders-only.md).

Every command and its events stay as rows (~300 KB per game, ~300 MB per 1,000 games). Rebuilds, replays, child games and `export.json` all read them. Keeping replay reads in one place (`loadReplay(game_id)`, not built yet) would let storage change behind it later. That is cheaper than designing archival now.

## Consequences

Cost-cut plan, only when needed (e.g. DB > 5 GB): (1) zstd-archive each finished game into one blob row; (2) move the blobs to object storage; (3) optionally drop commands of retired versions and keep their events.
