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

CREATE OR REPLACE FUNCTION api_get_goals(
    p_user_id INTEGER,
    p_entry_id INTEGER DEFAULT NULL
)
RETURNS SETOF vw_goal_progress
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    IF p_entry_id IS NOT NULL THEN
        PERFORM 1 FROM library_entries le
        WHERE le.id = p_entry_id AND le.user_id = p_user_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Library entry % not found', p_entry_id USING ERRCODE = 'P0002';
        END IF;
    END IF;

    RETURN QUERY
    SELECT * FROM vw_goal_progress gp
    WHERE gp.user_id = p_user_id
      AND (p_entry_id IS NULL OR gp.entry_id = p_entry_id)
    ORDER BY gp.created_at DESC, gp.goal_id DESC;
END;
$$;

CREATE OR REPLACE FUNCTION api_get_goal(
    p_user_id INTEGER,
    p_goal_id INTEGER
)
RETURNS SETOF vw_goal_progress
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT * FROM vw_goal_progress gp
    WHERE gp.user_id = p_user_id AND gp.goal_id = p_goal_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Goal % not found', p_goal_id USING ERRCODE = 'P0002';
    END IF;
END;
$$;
