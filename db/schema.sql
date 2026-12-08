CREATE TABLE users (
  id SERIAL PRIMARY KEY,
  display_name TEXT NOT NULL,
  avatar_url TEXT,
  steam_id TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  steam_synced_at TIMESTAMPTZ,
  CONSTRAINT uq_users_steam_id UNIQUE (steam_id)
);

CREATE TABLE sessions (
  id SERIAL PRIMARY KEY,
  user_id INT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  token_hash BYTEA NOT NULL,
  user_agent TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  expires_at TIMESTAMPTZ NOT NULL,
  CONSTRAINT uq_sessions_token_hash UNIQUE (token_hash),
  CONSTRAINT ck_token_hash_length CHECK (octet_length(token_hash) = 32)
);

CREATE INDEX idx_sessions_user ON sessions (user_id);

CREATE TABLE games (
  id SERIAL PRIMARY KEY,
  title TEXT NOT NULL,
  developer TEXT,
  release_date DATE,
  release_date_raw TEXT,
  steam_app_id INT,
  metadata_synced_at TIMESTAMPTZ,
  -- image paths under store_item_assets/, newer apps keep each image in a hash folder
  poster_path TEXT,
  header_path TEXT,
  CONSTRAINT uq_games_steam_app_id UNIQUE (steam_app_id)
);

CREATE TABLE genres (
  id SERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  CONSTRAINT uq_genre_name UNIQUE (name)
);

CREATE TABLE platforms (
  id SERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  CONSTRAINT uq_platform_name UNIQUE (name)
);

INSERT INTO
  platforms (name)
VALUES
  ('Windows'),
  ('macOS'),
  ('Linux');

CREATE TABLE game_genres (
  game_id INT NOT NULL REFERENCES games (id) ON DELETE CASCADE,
  genre_id INT NOT NULL REFERENCES genres (id) ON DELETE CASCADE,
  PRIMARY KEY (game_id, genre_id)
);

CREATE TABLE game_platforms (
  game_id INT NOT NULL REFERENCES games (id) ON DELETE CASCADE,
  platform_id INT NOT NULL REFERENCES platforms (id) ON DELETE CASCADE,
  PRIMARY KEY (game_id, platform_id)
);

CREATE TABLE library_entries (
  id SERIAL PRIMARY KEY,
  user_id INT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  game_id INT NOT NULL REFERENCES games (id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'backlog' CHECK (
    status IN (
      'backlog',
      'playing',
      'beaten',
      'completed',
      'dropped'
    )
  ),
  hours_played NUMERIC(7, 1) NOT NULL DEFAULT 0 CHECK (hours_played >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  beaten_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  last_played_at TIMESTAMPTZ,
  CONSTRAINT uq_entry UNIQUE (user_id, game_id),
  CONSTRAINT ck_beaten_has_date CHECK (
    status <> 'beaten'
    OR beaten_at IS NOT NULL
  ),
  CONSTRAINT ck_completed_has_date CHECK (
    status <> 'completed'
    OR completed_at IS NOT NULL
  )
);

CREATE INDEX idx_entries_game ON library_entries (game_id);

CREATE TABLE achievements (
  id SERIAL PRIMARY KEY,
  game_id INT NOT NULL REFERENCES games (id) ON DELETE CASCADE,
  api_name TEXT NOT NULL,
  name TEXT,
  description TEXT,
  hidden BOOLEAN NOT NULL DEFAULT false,
  icon_url TEXT,
  icon_gray_url TEXT,
  CONSTRAINT uq_achievement UNIQUE (game_id, api_name)
);

CREATE TABLE user_achievements (
  user_id INT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  achievement_id INT NOT NULL REFERENCES achievements (id) ON DELETE CASCADE,
  unlocked_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  PRIMARY KEY (user_id, achievement_id)
);

CREATE INDEX idx_ua_achievement ON user_achievements (achievement_id);

CREATE TABLE play_sessions (
  id SERIAL PRIMARY KEY,
  entry_id INT NOT NULL REFERENCES library_entries (id) ON DELETE CASCADE,
  notes TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  updated_at TIMESTAMPTZ
);

CREATE INDEX idx_sessions_entry ON play_sessions (entry_id);

CREATE TABLE goals (
  id SERIAL PRIMARY KEY,
  user_id INT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  game_id INT NOT NULL REFERENCES games (id) ON DELETE CASCADE,
  goal_type TEXT NOT NULL CHECK (goal_type IN ('beat', 'complete', 'custom')),
  title TEXT,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'achieved', 'dropped')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
  achieved_at TIMESTAMPTZ,
  CONSTRAINT ck_custom_goal_has_title CHECK (
    goal_type <> 'custom'
    OR NULLIF(BTRIM(title), '') IS NOT NULL
  ),
  CONSTRAINT ck_achieved_goal_has_date CHECK (
    status <> 'achieved'
    OR achieved_at IS NOT NULL
  )
);

CREATE INDEX idx_goals_user ON goals (user_id);

CREATE INDEX idx_goals_game ON goals (game_id);
