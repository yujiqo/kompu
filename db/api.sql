-------------------------
-- reusable read views --
-------------------------
CREATE VIEW vw_game_catalog AS
SELECT
    g.id,
    g.title,
    g.developer,
    g.release_date,
    g.release_date_raw,
    g.steam_app_id,
    g.poster_path,
    g.header_path,
    COALESCE((
        SELECT array_agg(ge.name ORDER BY ge.name) FROM game_genres gg
        JOIN genres ge ON ge.id = gg.genre_id
        WHERE gg.game_id = g.id
    ), ARRAY[]::TEXT[]) AS genres,
    COALESCE((
        SELECT array_agg(p.name ORDER BY p.name)
        FROM game_platforms gp
        JOIN platforms p ON p.id = gp.platform_id
        WHERE gp.game_id = g.id
    ), ARRAY[]::TEXT[]) AS platforms
FROM games g;

CREATE VIEW vw_library_entries AS
SELECT
    le.id AS entry_id,
    le.user_id,
    le.game_id,
    gc.steam_app_id,
    gc.poster_path,
    gc.header_path,
    gc.title AS game_title,
    gc.developer,
    gc.release_date,
    gc.release_date_raw,
    gc.genres,
    gc.platforms,
    le.status,
    le.hours_played,
    le.created_at,
    le.beaten_at,
    le.completed_at,
    le.last_played_at
FROM library_entries le
JOIN vw_game_catalog gc ON gc.id = le.game_id;

CREATE VIEW vw_achievement_progress AS
SELECT
    le.user_id,
    le.game_id,
    g.title AS game_title,
    COUNT(a.id)::BIGINT AS achievements_total,
    COUNT(ua.achievement_id)::BIGINT AS achievements_unlocked,
    COALESCE(ROUND(100.0 * COUNT(ua.achievement_id) / NULLIF(COUNT(a.id), 0), 1), 0::NUMERIC) AS achievement_percent
FROM library_entries le
JOIN games g ON g.id = le.game_id
LEFT JOIN achievements a ON a.game_id = le.game_id
LEFT JOIN user_achievements ua ON ua.achievement_id = a.id AND ua.user_id = le.user_id
GROUP BY le.user_id, le.game_id, g.title;

CREATE VIEW vw_goal_progress AS
SELECT
    gl.id AS goal_id,
    gl.user_id,
    le.id AS entry_id,
    gl.game_id,
    g.steam_app_id,
    g.title AS game_title,
    gl.goal_type,
    gl.title,
    gl.status,
    gl.created_at,
    gl.achieved_at,
    le.status AS library_status,
    le.hours_played,
    ap.achievements_total,
    ap.achievements_unlocked,
    ap.achievement_percent
FROM goals gl
JOIN games g ON g.id = gl.game_id
LEFT JOIN library_entries le ON le.user_id = gl.user_id AND le.game_id = gl.game_id
LEFT JOIN LATERAL (
    SELECT
        COUNT(a.id)::BIGINT AS achievements_total,
        COUNT(ua.achievement_id)::BIGINT AS achievements_unlocked,
        COALESCE(ROUND(100.0 * COUNT(ua.achievement_id) / NULLIF(COUNT(a.id), 0), 1), 0::NUMERIC) AS achievement_percent
    FROM achievements a
    LEFT JOIN user_achievements ua ON ua.achievement_id = a.id AND ua.user_id = gl.user_id
    WHERE a.game_id = gl.game_id
) ap ON true;

CREATE VIEW vw_hours_by_genre AS
SELECT
    le.user_id,
    ge.id AS genre_id,
    ge.name AS genre_name,
    COUNT(DISTINCT le.id)::BIGINT AS games_in_genre,
    COALESCE(SUM(le.hours_played), 0)::NUMERIC AS total_hours
FROM library_entries le
JOIN game_genres gg ON gg.game_id = le.game_id
JOIN genres ge ON ge.id = gg.genre_id
GROUP BY le.user_id, ge.id, ge.name;

CREATE VIEW vw_user_dashboard AS
WITH library_stats AS (
    SELECT
        u.id AS user_id,
        COUNT(le.id)::BIGINT AS games_total,
        COUNT(le.id) FILTER (WHERE le.status = 'backlog')::BIGINT AS games_backlog,
        COUNT(le.id) FILTER (WHERE le.status = 'playing')::BIGINT AS games_playing,
        COUNT(le.id) FILTER (WHERE le.status = 'beaten')::BIGINT AS games_beaten,
        COUNT(le.id) FILTER (WHERE le.status = 'completed')::BIGINT AS games_completed,
        COUNT(le.id) FILTER (WHERE le.status = 'dropped')::BIGINT AS games_dropped,
        COALESCE(SUM(le.hours_played), 0)::NUMERIC AS hours_total
    FROM users u
    LEFT JOIN library_entries le ON le.user_id = u.id
    GROUP BY u.id
), achievement_stats AS (
    SELECT
        u.id AS user_id,
        COUNT(a.id)::BIGINT AS achievements_total,
        COUNT(ua.achievement_id)::BIGINT AS achievements_unlocked
    FROM users u
    LEFT JOIN library_entries le ON le.user_id = u.id
    LEFT JOIN achievements a ON a.game_id = le.game_id
    LEFT JOIN user_achievements ua ON ua.user_id = u.id AND ua.achievement_id = a.id
    GROUP BY u.id
)
SELECT
    u.id AS user_id,
    u.display_name,
    ls.games_total,
    ls.games_backlog,
    ls.games_playing,
    ls.games_beaten,
    ls.games_completed,
    ls.games_dropped,
    ls.hours_total,
    ast.achievements_total,
    ast.achievements_unlocked,
    COALESCE(ROUND(100.0 * ast.achievements_unlocked / NULLIF(ast.achievements_total, 0), 1), 0::NUMERIC) AS achievement_percent
FROM users u
JOIN library_stats ls ON ls.user_id = u.id
JOIN achievement_stats ast ON ast.user_id = u.id;

-----------------------
-- trigger functions --
-----------------------
CREATE OR REPLACE FUNCTION trg_set_library_milestone_dates()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'beaten' AND NEW.beaten_at IS NULL THEN
        NEW.beaten_at := now();
    END IF;

    IF NEW.status = 'completed' AND NEW.completed_at IS NULL THEN
        NEW.completed_at := now();
    END IF;

    RETURN NEW;
END;
$$;
CREATE TRIGGER set_library_milestone_dates
BEFORE INSERT OR UPDATE ON library_entries
FOR EACH ROW EXECUTE FUNCTION trg_set_library_milestone_dates();

CREATE OR REPLACE FUNCTION trg_require_all_achievements_for_completed()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_total BIGINT;
    v_unlocked BIGINT;
BEGIN
    IF NEW.status <> 'completed' THEN RETURN NEW; END IF;

    SELECT COUNT(*) INTO v_total FROM achievements
    WHERE game_id = NEW.game_id;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'Cannot mark game % completed: it has no achievements', NEW.game_id
            USING ERRCODE = '23514';
    END IF;

    SELECT COUNT(*) INTO v_unlocked FROM user_achievements ua
    JOIN achievements a ON a.id = ua.achievement_id
    WHERE ua.user_id = NEW.user_id AND a.game_id = NEW.game_id;

    IF v_unlocked <> v_total THEN
        RAISE EXCEPTION 'Cannot mark game % completed: user has unlocked % of % achievements', NEW.game_id, v_unlocked, v_total
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;
CREATE TRIGGER require_all_achievements_for_completed
BEFORE INSERT OR UPDATE ON library_entries
FOR EACH ROW EXECUTE FUNCTION trg_require_all_achievements_for_completed();

-------------------------------
-- user and catalogue writes --
-------------------------------
CREATE OR REPLACE FUNCTION api_upsert_user(
    p_steam_id TEXT,
    p_display_name TEXT,
    p_avatar_url TEXT DEFAULT NULL
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_user_id INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_steam_id), '') IS NULL THEN
        RAISE EXCEPTION 'steam_id must not be empty' USING ERRCODE = '22023';
    END IF;
    IF NULLIF(BTRIM(p_display_name), '') IS NULL THEN
        RAISE EXCEPTION 'display_name must not be empty' USING ERRCODE = '22023';
    END IF;

    INSERT INTO users AS u (steam_id, display_name, avatar_url)
    VALUES (BTRIM(p_steam_id), BTRIM(p_display_name), p_avatar_url)
    ON CONFLICT (steam_id) DO UPDATE
       SET display_name = EXCLUDED.display_name, avatar_url = EXCLUDED.avatar_url
    RETURNING u.id INTO v_user_id;

    RETURN v_user_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_get_user(p_user_id INTEGER)
RETURNS TABLE (
    id INTEGER,
    display_name TEXT,
    avatar_url TEXT,
    steam_id TEXT,
    created_at TIMESTAMPTZ,
    steam_synced_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT u.id, u.display_name, u.avatar_url, u.steam_id,
           u.created_at, u.steam_synced_at
    FROM users u
    WHERE u.id = p_user_id;
$$;

CREATE OR REPLACE FUNCTION api_upsert_genres(p_names TEXT[])
RETURNS TABLE (genre_id INTEGER, name TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_name TEXT;
BEGIN
    FOR v_name IN
        SELECT DISTINCT BTRIM(x)
        FROM unnest(COALESCE(p_names, ARRAY[]::TEXT[])) AS input(x)
        WHERE BTRIM(x) <> ''
        ORDER BY BTRIM(x)
    LOOP
        INSERT INTO genres (name)
        VALUES (v_name)
        ON CONFLICT ON CONSTRAINT uq_genre_name DO NOTHING;

        SELECT g.id, g.name
        INTO genre_id, name
        FROM genres g
        WHERE g.name = v_name;

        RETURN NEXT;
    END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION api_upsert_game(
    p_steam_app_id INTEGER,
    p_title TEXT,
    p_developer TEXT,
    p_release_date DATE,
    p_release_date_raw TEXT,
    p_genres TEXT[] DEFAULT ARRAY[]::TEXT[],
    p_platforms TEXT[] DEFAULT ARRAY[]::TEXT[]
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_game_id INTEGER;
    v_genre_id INTEGER;
    v_platform_id INTEGER;
    v_name TEXT;
BEGIN
    IF NULLIF(BTRIM(p_title), '') IS NULL THEN
        RAISE EXCEPTION 'title must not be empty' USING ERRCODE = '22023';
    END IF;

    INSERT INTO games AS g (
        steam_app_id, title, developer, release_date, release_date_raw, metadata_synced_at
    )
    VALUES (
        p_steam_app_id,
        BTRIM(p_title),
        NULLIF(BTRIM(p_developer), ''),
        p_release_date,
        p_release_date_raw,
        now()
    )
    ON CONFLICT (steam_app_id) DO UPDATE
       SET title = EXCLUDED.title,
           developer = EXCLUDED.developer,
           release_date = EXCLUDED.release_date,
           release_date_raw = EXCLUDED.release_date_raw,
           metadata_synced_at = EXCLUDED.metadata_synced_at
    RETURNING g.id INTO v_game_id;

    DELETE FROM game_genres WHERE game_id = v_game_id;
    FOR v_name IN
        SELECT DISTINCT BTRIM(x)
        FROM unnest(COALESCE(p_genres, ARRAY[]::TEXT[])) AS input(x)
        WHERE BTRIM(x) <> ''
        ORDER BY BTRIM(x)
    LOOP
        SELECT u.genre_id INTO v_genre_id
        FROM api_upsert_genres(ARRAY[v_name]) AS u;

        INSERT INTO game_genres (game_id, genre_id)
        VALUES (v_game_id, v_genre_id)
        ON CONFLICT DO NOTHING;
    END LOOP;

    DELETE FROM game_platforms WHERE game_id = v_game_id;
    FOR v_name IN
        SELECT DISTINCT BTRIM(x)
        FROM unnest(COALESCE(p_platforms, ARRAY[]::TEXT[])) AS input(x)
        WHERE BTRIM(x) <> ''
        ORDER BY BTRIM(x)
    LOOP
        SELECT p.id INTO v_platform_id
        FROM platforms p
        WHERE LOWER(p.name) = LOWER(v_name);

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unknown platform: %', v_name USING ERRCODE = '22023';
        END IF;

        INSERT INTO game_platforms (game_id, platform_id)
        VALUES (v_game_id, v_platform_id)
        ON CONFLICT DO NOTHING;
    END LOOP;

    RETURN v_game_id;
END;
$$;

----------------------------
-- library and Steam data --
----------------------------

CREATE OR REPLACE FUNCTION api_add_library_entry(
    p_user_id INTEGER,
    p_game_id INTEGER,
    p_status TEXT DEFAULT 'backlog'
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_entry_id INTEGER;
BEGIN
    INSERT INTO library_entries (user_id, game_id, status)
    VALUES (p_user_id, p_game_id, p_status)
    ON CONFLICT (user_id, game_id) DO NOTHING
    RETURNING id INTO v_entry_id;

    IF v_entry_id IS NULL THEN
        SELECT le.id INTO v_entry_id FROM library_entries le
        WHERE le.user_id = p_user_id AND le.game_id = p_game_id;
    END IF;

    RETURN v_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_set_library_status(
    p_user_id INTEGER,
    p_entry_id INTEGER,
    p_status TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_entry_id INTEGER;
BEGIN
    UPDATE library_entries
    SET status = p_status
    WHERE id = p_entry_id AND user_id = p_user_id
    RETURNING id INTO v_entry_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id
            USING ERRCODE = 'P0002';
    END IF;

    RETURN v_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_import_owned_game(
    p_user_id INTEGER,
    p_steam_app_id INTEGER,
    p_title TEXT,
    p_hours_played NUMERIC,
    p_last_played_at TIMESTAMPTZ
)
RETURNS TABLE (
    game_id INTEGER,
    entry_id INTEGER,
    is_new BOOLEAN,
    previous_last_played_at TIMESTAMPTZ
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_game_id INTEGER;
    v_entry_id INTEGER;
    v_is_new BOOLEAN;
    v_previous_last_played_at TIMESTAMPTZ;
BEGIN
    IF p_steam_app_id IS NULL THEN
        RAISE EXCEPTION 'steam_app_id must not be null' USING ERRCODE = '22023';
    END IF;
    IF NULLIF(BTRIM(p_title), '') IS NULL THEN
        RAISE EXCEPTION 'title must not be empty' USING ERRCODE = '22023';
    END IF;
    IF p_hours_played IS NULL OR p_hours_played < 0 THEN
        RAISE EXCEPTION 'hours_played must be zero or greater' USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM users u WHERE u.id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % not found', p_user_id USING ERRCODE = 'P0002';
    END IF;

    -- metadata belongs to api_upsert_game, so only the title is touched here
    INSERT INTO games AS g (steam_app_id, title)
    VALUES (p_steam_app_id, BTRIM(p_title))
    ON CONFLICT (steam_app_id) DO UPDATE
       SET title = EXCLUDED.title
     WHERE g.title IS DISTINCT FROM EXCLUDED.title
    RETURNING g.id INTO v_game_id;

    IF v_game_id IS NULL THEN
        SELECT g.id INTO v_game_id FROM games g WHERE g.steam_app_id = p_steam_app_id;
    END IF;

    SELECT le.last_played_at INTO v_previous_last_played_at
    FROM library_entries le
    WHERE le.user_id = p_user_id AND le.game_id = v_game_id;
    v_is_new := NOT FOUND;

    -- status is only picked for a new entry, after that the user and achievement sync own it
    INSERT INTO library_entries AS le (user_id, game_id, status, hours_played, last_played_at)
    VALUES (
        p_user_id,
        v_game_id,
        CASE WHEN p_hours_played > 0 THEN 'playing' ELSE 'backlog' END,
        p_hours_played,
        p_last_played_at
    )
    ON CONFLICT ON CONSTRAINT uq_entry DO UPDATE
       SET hours_played = EXCLUDED.hours_played,
           last_played_at = EXCLUDED.last_played_at
    RETURNING le.id INTO v_entry_id;

    game_id := v_game_id;
    entry_id := v_entry_id;
    is_new := v_is_new;
    previous_last_played_at := v_previous_last_played_at;
    RETURN NEXT;
END;
$$;

CREATE OR REPLACE FUNCTION api_set_game_assets(
    p_steam_app_id INTEGER,
    p_poster_path TEXT,
    p_header_path TEXT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE games
    SET poster_path = NULLIF(BTRIM(p_poster_path), ''),
        header_path = NULLIF(BTRIM(p_header_path), '')
    WHERE steam_app_id = p_steam_app_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Game with steam_app_id % not found', p_steam_app_id USING ERRCODE = 'P0002';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION api_mark_user_synced(p_user_id INTEGER)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
AS $$
DECLARE
    v_synced_at TIMESTAMPTZ;
BEGIN
    UPDATE users
    SET steam_synced_at = now()
    WHERE id = p_user_id
    RETURNING steam_synced_at INTO v_synced_at;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % not found', p_user_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_synced_at;
END;
$$;

CREATE OR REPLACE PROCEDURE api_sync_game_achievements(
    p_user_id INTEGER,
    p_game_id INTEGER,
    p_achievements JSONB
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_item JSONB;
    v_api_name TEXT;
    v_achievement_id INTEGER;
    v_unlocked BOOLEAN;
    v_unlocked_at TIMESTAMPTZ;
    v_item_count BIGINT;
    v_distinct_count BIGINT;
BEGIN
    IF jsonb_typeof(p_achievements) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'achievements must be a complete JSON array'
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_array_elements(p_achievements) AS e(value)
        WHERE jsonb_typeof(e.value) <> 'object'
           OR NULLIF(BTRIM(e.value->>'api_name'), '') IS NULL
    ) THEN
        RAISE EXCEPTION 'Each achievement needs a non-empty api_name'
            USING ERRCODE = '22023';
    END IF;

    SELECT COUNT(*), COUNT(DISTINCT e.value->>'api_name')
    INTO v_item_count, v_distinct_count
    FROM jsonb_array_elements(p_achievements) AS e(value);

    IF v_item_count <> v_distinct_count THEN
        RAISE EXCEPTION 'Achievement api_name values must be unique within the snapshot'
            USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM games WHERE id = p_game_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Game % does not exist', p_game_id USING ERRCODE = 'P0002';
    END IF;
    PERFORM 1 FROM users WHERE id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % does not exist', p_user_id USING ERRCODE = 'P0002';
    END IF;

    FOR v_item IN
        SELECT e.value
        FROM jsonb_array_elements(p_achievements) AS e(value)
    LOOP
        v_api_name := BTRIM(v_item->>'api_name');
        v_unlocked := COALESCE((v_item->>'unlocked')::BOOLEAN, false);
        v_unlocked_at := NULLIF(v_item->>'unlocked_at', '')::TIMESTAMPTZ;

        INSERT INTO achievements AS a (
            game_id, api_name, name, description, hidden, icon_url, icon_gray_url
        )
        VALUES (
            p_game_id,
            v_api_name,
            NULLIF(v_item->>'name', ''),
            NULLIF(v_item->>'description', ''),
            COALESCE((v_item->>'hidden')::BOOLEAN, false),
            NULLIF(v_item->>'icon_url', ''),
            NULLIF(v_item->>'icon_gray_url', '')
        )
        ON CONFLICT (game_id, api_name) DO UPDATE
           SET name = EXCLUDED.name,
               description = EXCLUDED.description,
               hidden = EXCLUDED.hidden,
               icon_url = EXCLUDED.icon_url,
               icon_gray_url = EXCLUDED.icon_gray_url
        RETURNING a.id INTO v_achievement_id;

        IF v_unlocked THEN
            INSERT INTO user_achievements (user_id, achievement_id, unlocked_at)
            VALUES (p_user_id, v_achievement_id, COALESCE(v_unlocked_at, now()))
            ON CONFLICT (user_id, achievement_id) DO UPDATE
               SET unlocked_at = LEAST(
                   user_achievements.unlocked_at,
                   EXCLUDED.unlocked_at
               );
        ELSE
            DELETE FROM user_achievements
            WHERE user_id = p_user_id AND achievement_id = v_achievement_id;
        END IF;
    END LOOP;

    DELETE FROM achievements a
    WHERE a.game_id = p_game_id
      AND NOT EXISTS (
          SELECT 1
          FROM jsonb_array_elements(p_achievements) AS e(value)
          WHERE e.value->>'api_name' = a.api_name
      );

    WITH counts AS (
        SELECT
            le.id AS entry_id,
            COUNT(a.id)::BIGINT AS total,
            COUNT(ua.achievement_id)::BIGINT AS unlocked
        FROM library_entries le
        LEFT JOIN achievements a ON a.game_id = le.game_id
        LEFT JOIN user_achievements ua ON ua.user_id = le.user_id AND ua.achievement_id = a.id
        WHERE le.game_id = p_game_id
        GROUP BY le.id
    )
    UPDATE library_entries le
    SET status = CASE
        WHEN c.total > 0 AND c.unlocked = c.total THEN 'completed'
        WHEN le.status = 'completed' THEN 'beaten'
        ELSE le.status
    END
    FROM counts c
    WHERE le.id = c.entry_id
      AND (
          (c.total > 0 AND c.unlocked = c.total AND le.status <> 'completed')
          OR (le.status = 'completed' AND (c.total = 0 OR c.unlocked < c.total))
      );

    UPDATE goals gl
    SET status = 'achieved', achieved_at = now()
    WHERE gl.game_id = p_game_id
      AND gl.goal_type = 'complete'
      AND gl.status = 'active'
      AND EXISTS (
          SELECT 1
          FROM library_entries le
          WHERE le.user_id = gl.user_id
            AND le.game_id = gl.game_id
            AND le.status = 'completed'
      );
END;
$$;

-----------------------
-- note and goal API --
-----------------------

CREATE OR REPLACE FUNCTION api_add_play_session(
    p_user_id INTEGER,
    p_entry_id INTEGER,
    p_notes TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_session_id INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_notes), '') IS NULL THEN
        RAISE EXCEPTION 'notes must not be empty' USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM library_entries
    WHERE id = p_entry_id AND user_id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id
            USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO play_sessions (entry_id, notes)
    VALUES (p_entry_id, BTRIM(p_notes))
    RETURNING id INTO v_session_id;

    RETURN v_session_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_update_play_session(
    p_user_id INTEGER,
    p_session_id INTEGER,
    p_notes TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_session_id INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_notes), '') IS NULL THEN
        RAISE EXCEPTION 'notes must not be empty' USING ERRCODE = '22023';
    END IF;

    UPDATE play_sessions ps
    SET notes = BTRIM(p_notes), updated_at = now()
    FROM library_entries le
    WHERE ps.id = p_session_id
      AND le.id = ps.entry_id
      AND le.user_id = p_user_id
    RETURNING ps.id INTO v_session_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Note % not found', p_session_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_session_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_delete_play_session(
    p_user_id INTEGER,
    p_session_id INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_session_id INTEGER;
BEGIN
    DELETE FROM play_sessions ps
    USING library_entries le
    WHERE ps.id = p_session_id
      AND le.id = ps.entry_id
      AND le.user_id = p_user_id
    RETURNING ps.id INTO v_session_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Note % not found', p_session_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_session_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_create_goal(
    p_user_id INTEGER,
    p_entry_id INTEGER,
    p_goal_type TEXT,
    p_title TEXT DEFAULT NULL
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_game_id INTEGER;
    v_goal_id INTEGER;
BEGIN
    SELECT game_id INTO v_game_id
    FROM library_entries
    WHERE id = p_entry_id AND user_id = p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id
            USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO goals (user_id, game_id, goal_type, title)
    VALUES (p_user_id, v_game_id, p_goal_type, NULLIF(BTRIM(p_title), ''))
    RETURNING id INTO v_goal_id;

    RETURN v_goal_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_complete_goal(
    p_user_id INTEGER,
    p_goal_id INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_goal goals%ROWTYPE;
BEGIN
    SELECT * INTO v_goal
    FROM goals
    WHERE id = p_goal_id AND user_id = p_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Goal % not found', p_goal_id USING ERRCODE = 'P0002';
    END IF;
    IF v_goal.status <> 'active' THEN
        RAISE EXCEPTION 'Goal % is not active', p_goal_id USING ERRCODE = '23514';
    END IF;

    IF v_goal.goal_type <> 'custom' THEN
        -- beating a game never downgrades a completed entry
        UPDATE library_entries
        SET status = CASE
            WHEN v_goal.goal_type = 'complete' THEN 'completed'
            WHEN status = 'completed' THEN 'completed'
            ELSE 'beaten'
        END
        WHERE user_id = v_goal.user_id AND game_id = v_goal.game_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Goal % has no matching library entry', p_goal_id
                USING ERRCODE = '23514';
        END IF;
    END IF;

    UPDATE goals
    SET status = 'achieved', achieved_at = now()
    WHERE id = p_goal_id;

    RETURN p_goal_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_drop_goal(
    p_user_id INTEGER,
    p_goal_id INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_goal_id INTEGER;
BEGIN
    UPDATE goals
    SET status = 'dropped'
    WHERE id = p_goal_id
      AND user_id = p_user_id
      AND status = 'active'
    RETURNING id INTO v_goal_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active goal % not found', p_goal_id
            USING ERRCODE = 'P0002';
    END IF;

    RETURN v_goal_id;
END;
$$;

--------------
-- sessions --
--------------

CREATE OR REPLACE FUNCTION api_create_session(
    p_user_id INTEGER,
    p_token_hash BYTEA,
    p_user_agent TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_session_id INTEGER;
BEGIN
    PERFORM 1 FROM users WHERE id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % not found', p_user_id USING ERRCODE = 'P0002';
    END IF;

    DELETE FROM sessions
    WHERE user_id = p_user_id
      AND (expires_at <= now() OR last_seen_at <= now() - interval '7 days');

    INSERT INTO sessions (user_id, token_hash, user_agent, expires_at)
    VALUES (p_user_id, p_token_hash, left(p_user_agent, 300), now() + interval '30 days')
    RETURNING id INTO v_session_id;

    RETURN v_session_id;
END;
$$;

-- not STABLE: every lookup bumps last_seen_at
CREATE OR REPLACE FUNCTION api_get_session_user(p_token_hash BYTEA)
RETURNS TABLE (session_id INTEGER, user_id INTEGER)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    WITH touched AS (
        UPDATE sessions s
        SET last_seen_at = now()
        WHERE s.token_hash = p_token_hash
          AND s.expires_at > now()
          AND s.last_seen_at > now() - interval '7 days'
        RETURNING s.id, s.user_id
    )
    SELECT t.id, t.user_id FROM touched t;
END;
$$;

CREATE OR REPLACE FUNCTION api_get_sessions(
    p_user_id INTEGER,
    p_current_session_id INTEGER
)
RETURNS TABLE (
    id INTEGER,
    user_agent TEXT,
    created_at TIMESTAMPTZ,
    last_seen_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ,
    is_current BOOLEAN
)
LANGUAGE sql
STABLE
AS $$
    SELECT s.id, s.user_agent, s.created_at, s.last_seen_at, s.expires_at,
           s.id IS NOT DISTINCT FROM p_current_session_id
    FROM sessions s
    WHERE s.user_id = p_user_id
      AND s.expires_at > now()
      AND s.last_seen_at > now() - interval '7 days'
    ORDER BY s.last_seen_at DESC;
$$;

CREATE OR REPLACE FUNCTION api_delete_session(
    p_user_id INTEGER,
    p_session_id INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_session_id INTEGER;
BEGIN
    DELETE FROM sessions
    WHERE id = p_session_id AND user_id = p_user_id
    RETURNING id INTO v_session_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session % not found', p_session_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_session_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_delete_user_sessions(p_user_id INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_count INTEGER;
BEGIN
    DELETE FROM sessions WHERE user_id = p_user_id;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

-------------------------
-- API read functions --
-------------------------

CREATE OR REPLACE FUNCTION api_get_game_catalog()
RETURNS SETOF vw_game_catalog
LANGUAGE sql
STABLE
AS $$
    SELECT * FROM vw_game_catalog ORDER BY title;
$$;

CREATE OR REPLACE FUNCTION api_get_game(p_game_id INTEGER)
RETURNS SETOF vw_game_catalog
LANGUAGE sql
STABLE
AS $$
    SELECT * FROM vw_game_catalog WHERE id = p_game_id;
$$;

CREATE OR REPLACE FUNCTION api_get_genres()
RETURNS TABLE (id INTEGER, name TEXT)
LANGUAGE sql
STABLE
AS $$
    SELECT g.id, g.name FROM genres g ORDER BY g.name;
$$;

CREATE OR REPLACE FUNCTION api_get_platforms()
RETURNS TABLE (id INTEGER, name TEXT)
LANGUAGE sql
STABLE
AS $$
    SELECT p.id, p.name FROM platforms p ORDER BY p.name;
$$;

CREATE OR REPLACE FUNCTION api_get_library(
    p_user_id INTEGER,
    p_status TEXT DEFAULT NULL
)
RETURNS SETOF vw_library_entries
LANGUAGE sql
STABLE
AS $$
    SELECT *
    FROM vw_library_entries
    WHERE user_id = p_user_id
      AND (p_status IS NULL OR status = p_status)
    ORDER BY CASE status
        WHEN 'playing' THEN 0
        WHEN 'backlog' THEN 1
        WHEN 'beaten' THEN 2
        WHEN 'completed' THEN 3
        ELSE 4
    END, created_at DESC;
$$;

CREATE OR REPLACE FUNCTION api_get_entry(
    p_user_id INTEGER,
    p_entry_id INTEGER
)
RETURNS SETOF vw_library_entries
LANGUAGE sql
STABLE
AS $$
    SELECT *
    FROM vw_library_entries
    WHERE user_id = p_user_id AND entry_id = p_entry_id;
$$;

CREATE OR REPLACE FUNCTION api_get_achievements(
    p_user_id INTEGER,
    p_entry_id INTEGER
)
RETURNS TABLE (
    achievement_id INTEGER,
    game_id INTEGER,
    api_name TEXT,
    name TEXT,
    description TEXT,
    hidden BOOLEAN,
    icon_url TEXT,
    icon_gray_url TEXT,
    unlocked BOOLEAN,
    unlocked_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        a.id,
        a.game_id,
        a.api_name,
        a.name,
        a.description,
        a.hidden,
        a.icon_url,
        a.icon_gray_url,
        ua.achievement_id IS NOT NULL,
        ua.unlocked_at
    FROM library_entries le
    JOIN achievements a ON a.game_id = le.game_id
    LEFT JOIN user_achievements ua ON ua.achievement_id = a.id AND ua.user_id = le.user_id
    WHERE le.id = p_entry_id AND le.user_id = p_user_id
    ORDER BY a.id;
$$;

CREATE OR REPLACE FUNCTION api_get_play_sessions(
    p_user_id INTEGER,
    p_entry_id INTEGER
)
RETURNS TABLE (
    id INTEGER,
    entry_id INTEGER,
    game_id INTEGER,
    game_title TEXT,
    notes TEXT,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT ps.id, ps.entry_id, le.game_id, g.title, ps.notes, ps.created_at, ps.updated_at
    FROM play_sessions ps
    JOIN library_entries le ON le.id = ps.entry_id
    JOIN games g ON g.id = le.game_id
    WHERE le.user_id = p_user_id AND le.id = p_entry_id
    ORDER BY ps.created_at DESC, ps.id DESC;
$$;

CREATE OR REPLACE FUNCTION api_get_play_session(
    p_user_id INTEGER,
    p_session_id INTEGER
)
RETURNS TABLE (
    id INTEGER,
    entry_id INTEGER,
    game_id INTEGER,
    game_title TEXT,
    notes TEXT,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT ps.id, ps.entry_id, le.game_id, g.title, ps.notes, ps.created_at, ps.updated_at
    FROM play_sessions ps
    JOIN library_entries le ON le.id = ps.entry_id
    JOIN games g ON g.id = le.game_id
    WHERE le.user_id = p_user_id AND ps.id = p_session_id;
$$;

CREATE OR REPLACE FUNCTION api_get_goals(
    p_user_id INTEGER,
    p_entry_id INTEGER DEFAULT NULL
)
RETURNS SETOF vw_goal_progress
LANGUAGE sql
STABLE
AS $$
    SELECT *
    FROM vw_goal_progress
    WHERE user_id = p_user_id
      AND (p_entry_id IS NULL OR entry_id = p_entry_id)
    ORDER BY created_at DESC, goal_id DESC;
$$;

CREATE OR REPLACE FUNCTION api_get_goals_achieved_by_month(p_user_id INTEGER)
RETURNS TABLE (month TEXT, achieved BIGINT)
LANGUAGE sql
STABLE
AS $$
    SELECT to_char(date_trunc('month', gl.achieved_at), 'YYYY-MM'), COUNT(*)::BIGINT
    FROM goals gl
    WHERE gl.user_id = p_user_id AND gl.status = 'achieved'
    GROUP BY 1
    ORDER BY 1;
$$;

CREATE OR REPLACE FUNCTION api_get_dashboard(p_user_id INTEGER)
RETURNS SETOF vw_user_dashboard
LANGUAGE sql
STABLE
AS $$
    SELECT * FROM vw_user_dashboard WHERE user_id = p_user_id;
$$;

CREATE OR REPLACE FUNCTION api_get_games_missing_metadata(p_user_id INTEGER)
RETURNS TABLE (game_id INTEGER, steam_app_id INTEGER, title TEXT)
LANGUAGE sql
STABLE
AS $$
    SELECT g.id, g.steam_app_id, g.title
    FROM library_entries le
    JOIN games g ON g.id = le.game_id
    WHERE le.user_id = p_user_id AND g.metadata_synced_at IS NULL
    ORDER BY le.hours_played DESC, g.id;
$$;

-- games without any image path, so a game Steam has no assets for is asked again on the next sync
CREATE OR REPLACE FUNCTION api_get_games_missing_assets(p_user_id INTEGER)
RETURNS TABLE (steam_app_id INTEGER)
LANGUAGE sql
STABLE
AS $$
    SELECT g.steam_app_id
    FROM library_entries le
    JOIN games g ON g.id = le.game_id
    WHERE le.user_id = p_user_id
      AND g.steam_app_id IS NOT NULL
      AND g.poster_path IS NULL
      AND g.header_path IS NULL
    ORDER BY g.steam_app_id;
$$;

CREATE OR REPLACE FUNCTION api_get_metadata_progress(p_user_id INTEGER)
RETURNS TABLE (games_total BIGINT, games_with_metadata BIGINT)
LANGUAGE sql
STABLE
AS $$
    SELECT COUNT(*)::BIGINT,
           COUNT(*) FILTER (WHERE g.metadata_synced_at IS NOT NULL)::BIGINT
    FROM library_entries le
    JOIN games g ON g.id = le.game_id
    WHERE le.user_id = p_user_id;
$$;

CREATE OR REPLACE FUNCTION api_get_hours_by_genre(p_user_id INTEGER)
RETURNS SETOF vw_hours_by_genre
LANGUAGE sql
STABLE
AS $$
    SELECT *
    FROM vw_hours_by_genre
    WHERE user_id = p_user_id
    ORDER BY total_hours DESC, genre_name;
$$;
