# Games are played to the end: no save, resume or play-on

A game ends with the engine's result, a concession or a loss on time, and a loss on time is final (#86). There is no saving (casual or ranked), no resumed tables and no playing on untimed. Migration `0003` made saved games `abandoned` (no result) and games that were playing on `finished` with the result their flag had already written.

Supersedes the saved and resumed games of [ADR-0003](0003-one-rules-version-one-binary.md), the save and resume part of [ADR-0014](0014-rebuild-from-commands.md), the play-on sentences of [ADR-0013](0013-clock-lives-in-the-room.md), the play-on and resume rules for the seed in [ADR-0029](0029-seed-exported-after-game-ends.md), and the resume and play-on amendments of [ADR-0012](0012-hidden-info-per-player-view.md). A finished game now always exports its seed, unless it has a lineage.

## Consequences

- `play_on`, `save` and `save_withdraw` room entries still parse, and replay as nothing, so old logs rebuild.
- Games resumed before this change keep their `parent_game_id`: they still rebuild and export through their lineage, without a seed.
