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
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT u.id, u.display_name, u.avatar_url, u.steam_id,
           u.created_at, u.steam_synced_at
    FROM users u
    WHERE u.id = p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % not found', p_user_id USING ERRCODE = 'P0002';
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
