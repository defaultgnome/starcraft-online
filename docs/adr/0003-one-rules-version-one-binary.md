# One `rules_version`; one binary runs every live version

Superseded in part by [ADR-0031](0031-no-save-resume-or-play-on.md): there are no saved games, so none go idle or get resumed.

Engine code and data share one date-based `rules_version` (e.g. `2026.12.0`), bumped on any rules change (ability code, stats, points) and tagged in git. Each game stores its version and finishes on it, including saved games resumed weeks later (PRODUCT C6, F7). Content changes every 2–3 months and must ship within days (B3, B4), so instead of keeping old builds running, one server binary and one wasm hold every live version.

How it works:

- **Code** branches with `ctx.before(.vX)`, keyed on the version that made the change. `RulesVersion` is an ordered enum and `before()` is a `@compileError` once X is no longer supported, so retiring a version = raise `oldest_supported` and delete the dead branches the compiler points at. Ability code never uses `==` on versions.
- **Data:** base = newest. Older versions get whole-file override copies under `data/overrides/<ver>/`, resolved by walking back from base. No partial-merge code.
- **Events** are append-only: new kinds, or new fields with defaults; never rename, re-mean or remove (`wound_applied_v2`). Every replay plays with the current wasm `apply`.
- **Retiring** a version happens only when no unfinished game uses it; saved games idle for more than 6 months are marked abandoned. Every `data-<ver>.json` is kept forever so old replays still render.

## Considered options

- **Separate `ENGINE_VERSION` + `data_version`.** Two numbers to keep consistent for no gain.
- **Per-version workers or old builds kept running.** Ops cost, and rules out plain-restart deploys ([ADR-0015](0015-plain-restart-deploys.md)).
- **Migrating running games to the new rules.** Breaks C6.

## Consequences

- Lists store no version; a list is checked against the current version when it joins a table.
- CI runs the replay corpus: re-run `step` for each live version and compare events, and `apply` every replay (retired versions included) to the end.
- Pre-release exception: until the v1.0.0 release (v0.1.0 does not end it), events changed in place under `2026.12.0` (weapon names became weapon ids, #45). A dev database from before the change may fail to rebuild its stored games; reset it.
- Pre-release exception, again (#58): `Player.score_log` and `VictoryPointsScored.marker` were added under `2026.12.0`. Both have defaults, so stored replays and games still load; their stored events carry no `marker`, and old games' `score_log` fills in only as they are rebuilt from commands.
  The view now holds `score_log`, so the State hash of every game changes with this commit. The ADR-0006 desync check compares a client's hash with the server's, so a client still running the old wasm shows a desync and refetches state: reload after deploy.
  Mission VP at the end of a Round is now one event per Mission Marker (`marker` set) plus one for the rest (`marker` null), where it was one event per player; the replay corpus was re-recorded. Stored games rebuild from commands (ADR-0014), so their State hash changes again: reload after deploy.
- Pre-release exception, again (#75): the `draft_pick` Decision gained `owners` (who brought each option) under `2026.12.0`, and the stored `draft_pick` events gained `owners`, from the same commands.
- Pre-release exception, again (#79): the event `damage_dealt` was added under `2026.12.0`; the replay corpus games with casualties had their events recomputed from the same commands. `Decision.Casualties.eligible`, `AbilityInput.indicator` and `Command.UnitPath.remove_out_of_coherency` are new fields too.
  The view holds the Decisions, so the State hash of a game waiting on one of these changes. A client still running the old wasm shows a desync and refetches state: reload after deploy.
- Pre-release exception, again (#85): SIEGE MODE now bars Move, Disengage, Run and Charge under `2026.12.0` (R-202). A stored game whose log moved, ran or charged a sieged Unit no longer rebuilds; reset the database.
- Pre-release exception, again (#86): R-034 and the shipped map data changed under `2026.12.0` (access points moved to ramps). Stored games keep the map they started with, and a platform there keeps its own access points.
- Pre-release exception (#86): stored events were dropped and replays are re-run from commands ([ADR-0034](0034-game-logs-keep-orders-only.md)), so a rules change can break a replay under a week old.
- Pre-release exception, again (#92): the `ChoiceKind.first_player_marker` variant was removed under `2026.12.0`: the Roll-Off winner now takes the First Player Marker at once (R-203), so a game opens on `first_activation` instead. The replay corpus `engine/tests/replays/v2026_12/seed_{2,7,31,41}.json` was re-recorded.
  The opening events and the Decisions in the view change, so the State hash of every game changes, and a stored game waiting on the old Choice no longer parses. A client still running the old wasm shows a desync and refetches state: reload after deploy.
- Pre-release exception, again (#99): the Seed map was removed from the `2026.12.0` content and Hollowmere Divide shows as Default_Standard (tag `hollowmere_divide` kept). Stored games keep the Battlefield in their Setup; a `games.map_id` of `seed` is never read.
- Pre-release exception, again (#106): no Surge Die is rolled against a target without a matching Surge tag under `2026.12.0` (R-219), so later dice differ. The replay corpus `seed_7` and `seed_41` were re-recorded. A stored game whose log attacked such a target may rebuild differently (other dice, possibly another game) or not at all; reset the database.
