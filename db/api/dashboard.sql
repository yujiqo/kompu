CREATE OR REPLACE FUNCTION api_get_dashboard(p_user_id INTEGER)
RETURNS SETOF vw_user_dashboard
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT * FROM vw_user_dashboard ud WHERE ud.user_id = p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'User % not found', p_user_id USING ERRCODE = 'P0002';
    END IF;
END;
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
