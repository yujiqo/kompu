DROP VIEW IF EXISTS vw_library_detailed CASCADE;
DROP FUNCTION IF EXISTS fn_user_completed_count(INT) CASCADE;
DROP PROCEDURE IF EXISTS sp_mark_completed(INT) CASCADE;

CREATE VIEW vw_library_detailed AS
SELECT
    u.display_name,
    g.title,
    p.name AS platform,
    le.status,
    le.hours_played,
    le.completion_percent,
    le.date_added,
    le.date_completed
FROM library_entries le
JOIN users u ON u.user_id = le.user_id
JOIN games g ON g.game_id = le.game_id
JOIN platforms p ON p.platform_id = le.platform_id
ORDER BY u.display_name, g.title, p.name;

CREATE OR REPLACE FUNCTION fn_user_completed_count(p_user_id INT)
RETURNS BIGINT
LANGUAGE sql
STABLE
AS $$
SELECT COUNT(*)
FROM library_entries
WHERE user_id = p_user_id
  AND status IN ('completed', 'finished');
$$;

CREATE OR REPLACE PROCEDURE sp_mark_completed(p_entry_id INT)
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE library_entries
    SET status = 'completed',
        completion_percent = 100
    WHERE entry_id = p_entry_id
      AND status <> 'completed';
END;
$$;
