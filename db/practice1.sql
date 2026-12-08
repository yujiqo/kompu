SELECT title AS game, developer AS studio
FROM games
ORDER BY release_year DESC
LIMIT 10;

SELECT title, release_year, developer
FROM games
WHERE release_year BETWEEN 2015 AND 2020
  AND developer IN ('Valve', 'FromSoftware, Inc.')
ORDER BY release_year DESC, title;

SELECT
    g.title,
    le.status,
    le.hours_played
FROM library_entries le
JOIN games g ON g.game_id = le.game_id
WHERE le.hours_played > 0
ORDER BY le.hours_played DESC, g.title ASC
LIMIT 10;

SELECT
    le.status,
    COUNT(*)                        AS games,
    ROUND(SUM(le.hours_played), 1)  AS total_hours,
    ROUND(AVG(le.hours_played), 1)  AS avg_hours,
    MAX(le.hours_played)            AS max_hours
FROM library_entries le
GROUP BY le.status
ORDER BY total_hours DESC;

SELECT
    g.developer,
    COUNT(*)                     AS games,
    ROUND(SUM(le.hours_played), 1) AS total_hours
FROM library_entries le
JOIN games g ON g.game_id = le.game_id
GROUP BY g.developer
HAVING COUNT(*) >= 2
ORDER BY games DESC, g.developer;
