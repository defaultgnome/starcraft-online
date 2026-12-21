-- Saving, resuming and play-on are gone (#86). Saved games end with no result.
UPDATE games SET status = 'abandoned' WHERE status = 'saved';
-- A game playing on after a loss on time keeps the result its flag already wrote.
UPDATE games SET status = 'finished' WHERE status = 'live' AND (SELECT count(*)
  FROM game_commands c WHERE c.game_id = games.id AND c.user_id IS NULL
  AND c.command_json LIKE '{"play_on":%') >= 2;
