-- A log keeps the orders only; replays re-run them (#86, ADR-0034). The column goes next release.
UPDATE game_commands SET events_json = '[]' WHERE events_json <> '[]';
