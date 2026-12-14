-- Set when a game's command log is deleted, a week after it ended (ADR-0033).
ALTER TABLE games ADD COLUMN replay_purged_at INTEGER;
