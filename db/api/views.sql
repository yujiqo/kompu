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
    COUNT(a.id)::BIGINT AS achievements_total,
    COUNT(ua.achievement_id)::BIGINT AS achievements_unlocked,
    COALESCE(ROUND(100.0 * COUNT(ua.achievement_id) / NULLIF(COUNT(a.id), 0), 1), 0::NUMERIC) AS achievement_percent
FROM library_entries le
LEFT JOIN achievements a ON a.game_id = le.game_id
LEFT JOIN user_achievements ua ON ua.achievement_id = a.id AND ua.user_id = le.user_id
GROUP BY le.user_id, le.game_id;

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
    COALESCE(ap.achievements_total, 0) AS achievements_total,
    COALESCE(ap.achievements_unlocked, 0) AS achievements_unlocked,
    COALESCE(ap.achievement_percent, 0) AS achievement_percent
FROM goals gl
JOIN games g ON g.id = gl.game_id
LEFT JOIN library_entries le ON le.user_id = gl.user_id AND le.game_id = gl.game_id
LEFT JOIN vw_achievement_progress ap ON ap.user_id = gl.user_id AND ap.game_id = gl.game_id;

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
        user_id,
        SUM(achievements_total)::BIGINT AS achievements_total,
        SUM(achievements_unlocked)::BIGINT AS achievements_unlocked
    FROM vw_achievement_progress
    GROUP BY user_id
)
SELECT
    u.id AS user_id,
    ls.games_total,
    ls.games_backlog,
    ls.games_playing,
    ls.games_beaten,
    ls.games_completed,
    ls.games_dropped,
    ls.hours_total,
    COALESCE(ast.achievements_total, 0) AS achievements_total,
    COALESCE(ast.achievements_unlocked, 0) AS achievements_unlocked,
    COALESCE(ROUND(100.0 * ast.achievements_unlocked / NULLIF(ast.achievements_total, 0), 1), 0::NUMERIC) AS achievement_percent
FROM users u
JOIN library_stats ls ON ls.user_id = u.id
LEFT JOIN achievement_stats ast ON ast.user_id = u.id;
