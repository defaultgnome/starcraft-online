CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  email TEXT UNIQUE COLLATE NOCASE,
  email_verified_at INTEGER,
  password_hash TEXT,
  discord_id TEXT UNIQUE,
  icon_id INTEGER NOT NULL DEFAULT 0,
  settings_json TEXT NOT NULL DEFAULT '{}',
  flags INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER,
  deleted_at INTEGER
);
CREATE TABLE sessions (
  token_hash BLOB PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX sessions_user ON sessions(user_id);
CREATE TABLE email_tokens (
  token_hash BLOB PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id),
  kind TEXT NOT NULL CHECK (kind IN ('verify', 'reset')),
  email TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  used_at INTEGER
);
CREATE TABLE achievements (
  user_id INTEGER NOT NULL REFERENCES users(id),
  achievement_id TEXT NOT NULL,
  rank INTEGER NOT NULL DEFAULT 0,
  progress INTEGER NOT NULL DEFAULT 0,
  unlocked_at INTEGER,
  PRIMARY KEY (user_id, achievement_id)
);
CREATE TABLE lists (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id),
  name TEXT NOT NULL,
  faction TEXT NOT NULL,
  scale TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX lists_user ON lists(user_id, updated_at);
CREATE TABLE games (
  id INTEGER PRIMARY KEY,
  status TEXT NOT NULL CHECK (status IN ('setup','live','saved','finished','abandoned')),
  settings_json TEXT NOT NULL,
  map_id TEXT, mission_id TEXT, deployment_id TEXT,
  seed BLOB NOT NULL,
  rules_version TEXT NOT NULL,
  ranked INTEGER NOT NULL,
  parent_game_id INTEGER REFERENCES games(id),
  parent_seq INTEGER,
  created_at INTEGER NOT NULL,
  ended_at INTEGER,
  winner_user_id INTEGER REFERENCES users(id)
);
CREATE TABLE game_players (
  game_id INTEGER NOT NULL REFERENCES games(id),
  seat INTEGER NOT NULL CHECK (seat IN (0, 1)),
  user_id INTEGER NOT NULL REFERENCES users(id),
  faction TEXT NOT NULL,
  list_snapshot_json TEXT NOT NULL,
  vp INTEGER NOT NULL DEFAULT 0,
  result TEXT CHECK (result IN ('win', 'loss', 'draw')),
  PRIMARY KEY (game_id, seat)
);
CREATE INDEX game_players_user ON game_players(user_id, game_id);
CREATE TABLE game_commands (
  game_id INTEGER NOT NULL REFERENCES games(id),
  seq INTEGER NOT NULL,
  user_id INTEGER REFERENCES users(id),
  ts INTEGER NOT NULL,
  command_json TEXT NOT NULL,
  events_json TEXT NOT NULL,
  PRIMARY KEY (game_id, seq)
);
CREATE TABLE chat_messages (
  id INTEGER PRIMARY KEY,
  channel TEXT NOT NULL,
  user_id INTEGER NOT NULL REFERENCES users(id),
  text TEXT NOT NULL,
  ts INTEGER NOT NULL
);
