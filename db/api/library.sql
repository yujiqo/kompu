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
    ORDER BY last_played_at DESC NULLS LAST, game_title;
$$;

CREATE OR REPLACE FUNCTION api_get_entry(
    p_user_id INTEGER,
    p_entry_id INTEGER
)
RETURNS SETOF vw_library_entries
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT * FROM vw_library_entries le
    WHERE le.user_id = p_user_id AND le.entry_id = p_entry_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id USING ERRCODE = 'P0002';
    END IF;
END;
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
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    PERFORM 1 FROM library_entries le
    WHERE le.id = p_entry_id AND le.user_id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id USING ERRCODE = 'P0002';
    END IF;

    RETURN QUERY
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
END;
$$;
