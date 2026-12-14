-- A log keeps the orders only; replays re-run them (#86, ADR-0034).
UPDATE game_commands SET events_json = '[]' WHERE events_json <> '[]';
