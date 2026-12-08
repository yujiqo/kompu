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
