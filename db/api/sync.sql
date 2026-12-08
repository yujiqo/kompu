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
    v_unknown_platform TEXT;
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
    INSERT INTO genres (name)
    SELECT DISTINCT BTRIM(x) FROM unnest(p_genres) AS x
    WHERE BTRIM(x) <> ''
    ON CONFLICT ON CONSTRAINT uq_genre_name DO NOTHING;
    INSERT INTO game_genres (game_id, genre_id)
    SELECT v_game_id, ge.id FROM genres ge
    WHERE ge.name IN (SELECT BTRIM(x) FROM unnest(p_genres) AS x);

    SELECT BTRIM(x) INTO v_unknown_platform FROM unnest(p_platforms) AS x
    WHERE BTRIM(x) <> ''
      AND NOT EXISTS (SELECT 1 FROM platforms p WHERE LOWER(p.name) = LOWER(BTRIM(x)))
    LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'Unknown platform: %', v_unknown_platform USING ERRCODE = '22023';
    END IF;

    DELETE FROM game_platforms WHERE game_id = v_game_id;
    INSERT INTO game_platforms (game_id, platform_id)
    SELECT v_game_id, p.id FROM platforms p
    WHERE LOWER(p.name) IN (SELECT LOWER(BTRIM(x)) FROM unnest(p_platforms) AS x);

    RETURN v_game_id;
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
    is_new BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_game_id INTEGER;
    v_entry_id INTEGER;
    v_is_new BOOLEAN;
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

    v_is_new := NOT EXISTS (
        SELECT 1 FROM library_entries le
        WHERE le.user_id = p_user_id AND le.game_id = v_game_id
    );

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

    WITH wanted AS (
        SELECT le.id AS entry_id, CASE
            WHEN ap.achievements_total > 0
                 AND ap.achievements_unlocked = ap.achievements_total THEN 'completed'
            WHEN le.status = 'completed' THEN 'beaten'
            ELSE le.status
        END AS status
        FROM library_entries le
        JOIN vw_achievement_progress ap ON ap.user_id = le.user_id AND ap.game_id = le.game_id
        WHERE le.game_id = p_game_id
    )
    UPDATE library_entries le
    SET status = w.status
    FROM wanted w
    WHERE le.id = w.entry_id AND le.status <> w.status;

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
