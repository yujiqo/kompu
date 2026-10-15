\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE test_ids (
    user_a_id INTEGER,
    user_b_id INTEGER,
    game_id INTEGER,
    entry_a_id INTEGER,
    duplicate_entry_id INTEGER,
    entry_b_id INTEGER,
    goal_a_id INTEGER,
    goal_b_api_id INTEGER,
    note_id INTEGER,
    beat_game_id INTEGER,
    beat_entry_id INTEGER,
    beat_goal_id INTEGER,
    drop_goal_id INTEGER
) ON COMMIT DROP;

SELECT api_upsert_user(
    '76561198000000001', 'Database Test A', 'https://example.test/a.png'
) AS user_a_id \gset
SELECT api_upsert_user(
    '76561198000000002', 'Database Test B', NULL
) AS user_b_id \gset

SELECT api_upsert_user(
    '76561198000000001', 'Database Test A', 'https://example.test/a2.png'
) AS user_a_again_id \gset

SELECT api_upsert_game(
    990001,
    'Kompu SQL Test Game',
    'Test Studio',
    DATE '2025-01-15',
    '15 Jan, 2025',
    ARRAY['RPG', 'Puzzle', 'RPG'],
    ARRAY['Windows', 'Linux']
) AS game_id \gset

SELECT api_add_library_entry(:user_a_id, :game_id, 'playing') AS entry_a_id \gset
SELECT api_add_library_entry(:user_b_id, :game_id, 'playing') AS entry_b_id \gset
SELECT api_add_library_entry(:user_a_id, :game_id, 'backlog') AS entry_a_again_id \gset

INSERT INTO test_ids (
    user_a_id, user_b_id, game_id, entry_a_id, duplicate_entry_id, entry_b_id
)
VALUES (
    :user_a_id, :user_b_id, :game_id, :entry_a_id, :entry_a_again_id, :entry_b_id
);

DO $$
DECLARE
    v_ids test_ids%ROWTYPE;
BEGIN
    SELECT * INTO v_ids FROM test_ids;

    IF v_ids.entry_a_id <> v_ids.duplicate_entry_id THEN
        RAISE EXCEPTION 'Adding a duplicate user/game entry did not return the existing id';
    END IF;
    IF (SELECT COUNT(*) FROM users WHERE steam_id = '76561198000000001') <> 1 THEN
        RAISE EXCEPTION 'User upsert created a duplicate Steam user';
    END IF;
    IF (SELECT COUNT(*) FROM game_genres WHERE game_id = v_ids.game_id) <> 2 THEN
        RAISE EXCEPTION 'Game upsert did not de-duplicate and attach genres';
    END IF;
    IF (SELECT COUNT(*) FROM game_platforms WHERE game_id = v_ids.game_id) <> 2 THEN
        RAISE EXCEPTION 'Game upsert did not attach platforms';
    END IF;
END;
$$;

SELECT api_set_steam_playtime(:user_a_id, :game_id, 12.5);
SELECT api_add_play_session(:entry_a_id, 'Test note for the library entry') AS note_id \gset
SELECT api_create_goal(:user_a_id, :game_id, 'complete') AS goal_a_id \gset

UPDATE test_ids
SET goal_a_id = :goal_a_id,
    note_id = :note_id;

SELECT api_set_library_status(:entry_a_id, 'beaten');
DO $$
BEGIN
    IF (SELECT beaten_at IS NULL FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) THEN
        RAISE EXCEPTION 'beaten_at was not set';
    END IF;
END;
$$;
SELECT api_set_library_status(:entry_a_id, 'playing');
DO $$
BEGIN
    IF (SELECT beaten_at IS NULL FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) THEN
        RAISE EXCEPTION 'beaten_at was cleared when status changed';
    END IF;
END;
$$;

DO $$
DECLARE
    v_entry_id INTEGER;
BEGIN
    SELECT entry_a_id INTO v_entry_id FROM test_ids;
    BEGIN
        PERFORM api_set_library_status(v_entry_id, 'completed');
        RAISE EXCEPTION 'Expected incomplete completion to be rejected'
            USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN check_violation THEN NULL;
    END;
END;
$$;

SAVEPOINT before_sync_rollback_test;
CALL api_sync_game_achievements(
    :user_a_id,
    :game_id,
    '[
       {"api_name":"ach_one","name":"First","description":"First test achievement","unlocked":true,"unlocked_at":"2025-01-20T10:00:00Z"},
       {"api_name":"ach_two","name":"Second","description":"Second test achievement","unlocked":true,"unlocked_at":"2025-01-21T10:00:00Z"}
     ]'::JSONB
);
DO $$
BEGIN
    IF (SELECT status FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) <> 'completed' THEN
        RAISE EXCEPTION 'Achievement sync did not promote a fully unlocked game';
    END IF;
END;
$$;
ROLLBACK TO SAVEPOINT before_sync_rollback_test;
DO $$
BEGIN
    IF (SELECT status FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) <> 'playing' THEN
        RAISE EXCEPTION 'Rollback did not restore the prior library status';
    END IF;
    IF EXISTS (
        SELECT 1 FROM achievements WHERE game_id = (SELECT game_id FROM test_ids)
    ) THEN
        RAISE EXCEPTION 'Rollback left achievement catalogue rows behind';
    END IF;
END;
$$;

CALL api_sync_game_achievements(
    :user_a_id,
    :game_id,
    '[
       {"api_name":"ach_one","name":"First","description":"First test achievement","unlocked":true,"unlocked_at":"2025-01-20T10:00:00Z"},
       {"api_name":"ach_two","name":"Second","description":"Second test achievement","unlocked":true,"unlocked_at":"2025-01-21T10:00:00Z"}
     ]'::JSONB
);
CALL api_sync_game_achievements(
    :user_b_id,
    :game_id,
    '[
       {"api_name":"ach_one","name":"First","description":"First test achievement","unlocked":true,"unlocked_at":"2025-01-22T10:00:00Z"},
       {"api_name":"ach_two","name":"Second","description":"Second test achievement","unlocked":true,"unlocked_at":"2025-01-23T10:00:00Z"}
     ]'::JSONB
);

DO $$
BEGIN
    IF (SELECT COUNT(*) FROM library_entries
        WHERE game_id = (SELECT game_id FROM test_ids)
          AND status = 'completed') <> 2 THEN
        RAISE EXCEPTION 'Achievement sync did not complete both users at 100 percent';
    END IF;
    IF (SELECT status FROM goals WHERE id = (SELECT goal_a_id FROM test_ids)) <> 'achieved' THEN
        RAISE EXCEPTION '100-percent sync did not achieve the active complete goal';
    END IF;
    IF (SELECT completed_at IS NULL FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) THEN
        RAISE EXCEPTION 'completed_at was not set';
    END IF;
END;
$$;

SELECT api_create_goal(:user_b_id, :game_id, 'complete') AS goal_b_api_id \gset
SELECT api_complete_goal(:goal_b_api_id);
UPDATE test_ids SET goal_b_api_id = :goal_b_api_id;
DO $$
BEGIN
    IF (SELECT status FROM goals WHERE id = (SELECT goal_b_api_id FROM test_ids)) <> 'achieved' THEN
        RAISE EXCEPTION 'Completing an active complete goal did not achieve it';
    END IF;
END;
$$;

CALL api_sync_game_achievements(
    :user_a_id,
    :game_id,
    '[
       {"api_name":"ach_one","name":"First","description":"First test achievement","unlocked":true,"unlocked_at":"2025-01-20T10:00:00Z"},
       {"api_name":"ach_two","name":"Second","description":"Second test achievement","unlocked":true,"unlocked_at":"2025-01-21T10:00:00Z"},
       {"api_name":"ach_three","name":"Third","description":"New test achievement","unlocked":false}
     ]'::JSONB
);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM library_entries
        WHERE game_id = (SELECT game_id FROM test_ids)
          AND status = 'beaten') <> 2 THEN
        RAISE EXCEPTION 'Adding an achievement did not downgrade prior 100-percent entries';
    END IF;
    IF (SELECT COUNT(*) FROM vw_achievement_progress
        WHERE game_id = (SELECT game_id FROM test_ids)
          AND achievements_total = 3
          AND achievements_unlocked = 2) <> 2 THEN
        RAISE EXCEPTION 'Achievement progress view returned incorrect counts';
    END IF;
END;
$$;

DO $$
DECLARE
    v_user_id INTEGER;
    v_game_id INTEGER;
BEGIN
    SELECT user_a_id, game_id INTO v_user_id, v_game_id FROM test_ids;
    BEGIN
        CALL api_sync_game_achievements(
            v_user_id,
            v_game_id,
            '[{"api_name":"duplicate"},{"api_name":"duplicate"}]'::JSONB
        );
        RAISE EXCEPTION 'Expected duplicate achievement identifiers to be rejected'
            USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
END;
$$;

SELECT api_upsert_game(
    NULL,
    'Kompu SQL Beat Goal Test',
    'Test Studio',
    NULL,
    'Coming soon',
    ARRAY[]::TEXT[],
    ARRAY['Windows']
) AS beat_game_id \gset
SELECT api_add_library_entry(:user_a_id, :beat_game_id, 'playing') AS beat_entry_id \gset
SELECT api_create_goal(:user_a_id, :beat_game_id, 'beat') AS beat_goal_id \gset
SELECT api_complete_goal(:beat_goal_id);
SELECT api_create_goal(:user_b_id, :beat_game_id, 'beat') AS drop_goal_id \gset
SELECT api_drop_goal(:drop_goal_id);

UPDATE test_ids
SET beat_game_id = :beat_game_id,
    beat_entry_id = :beat_entry_id,
    beat_goal_id = :beat_goal_id,
    drop_goal_id = :drop_goal_id;

DO $$
BEGIN
    IF (SELECT status FROM library_entries WHERE id = (SELECT beat_entry_id FROM test_ids)) <> 'beaten' THEN
        RAISE EXCEPTION 'Completing a beat goal did not set the library entry to beaten';
    END IF;
    IF (SELECT beaten_at IS NULL FROM library_entries WHERE id = (SELECT beat_entry_id FROM test_ids)) THEN
        RAISE EXCEPTION 'Beat goal did not set beaten_at';
    END IF;
    IF (SELECT status FROM goals WHERE id = (SELECT drop_goal_id FROM test_ids)) <> 'dropped' THEN
        RAISE EXCEPTION 'Dropping a goal did not change its status';
    END IF;
END;
$$;

DO $$
DECLARE
    v_user_id INTEGER;
    v_game_id INTEGER;
    v_entry_id INTEGER;
BEGIN
    SELECT user_a_id, game_id, entry_a_id
    INTO v_user_id, v_game_id, v_entry_id
    FROM test_ids;

    IF NOT EXISTS (SELECT 1 FROM api_get_user(v_user_id)) THEN
        RAISE EXCEPTION 'api_get_user returned no row';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_game(v_game_id)) THEN
        RAISE EXCEPTION 'api_get_game returned no row';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_game_catalog() WHERE id = v_game_id) THEN
        RAISE EXCEPTION 'api_get_game_catalog omitted the test game';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_library(v_user_id) WHERE entry_id = v_entry_id) THEN
        RAISE EXCEPTION 'api_get_library omitted the test entry';
    END IF;
    IF (SELECT COUNT(*) FROM api_get_achievements(v_game_id, v_user_id)) <> 3 THEN
        RAISE EXCEPTION 'api_get_achievements returned the wrong number of rows';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_play_sessions(v_user_id, v_entry_id)) THEN
        RAISE EXCEPTION 'api_get_play_sessions returned no note';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_goals(v_user_id)) THEN
        RAISE EXCEPTION 'api_get_goals returned no rows';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_dashboard(v_user_id)) THEN
        RAISE EXCEPTION 'api_get_dashboard returned no row';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_hours_by_genre(v_user_id)) THEN
        RAISE EXCEPTION 'api_get_hours_by_genre returned no rows';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_genres()) THEN
        RAISE EXCEPTION 'api_get_genres returned no rows';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM api_get_platforms()) THEN
        RAISE EXCEPTION 'api_get_platforms returned no rows';
    END IF;
END;
$$;

------------------
-- index checks --
------------------
DO $$
DECLARE
    v_expected TEXT[] := ARRAY[
        'idx_entries_game',
        'idx_ua_achievement',
        'idx_sessions_entry',
        'idx_goals_user',
        'idx_goals_game',
        'uq_users_steam_id',
        'uq_games_steam_app_id',
        'uq_genre_name',
        'uq_platform_name',
        'uq_entry',
        'uq_achievement'
    ];
    v_index TEXT;
BEGIN
    FOREACH v_index IN ARRAY v_expected LOOP
        IF to_regclass(format('public.%I', v_index)) IS NULL THEN
            RAISE EXCEPTION 'Expected index % is missing', v_index;
        END IF;
    END LOOP;

    IF to_regclass('public.idx_entries_user') IS NOT NULL THEN
        RAISE EXCEPTION 'idx_entries_user is redundant with uq_entry';
    END IF;
    IF to_regclass('public.idx_achievements_game') IS NOT NULL THEN
        RAISE EXCEPTION 'idx_achievements_game is redundant with uq_achievement';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_indexes
        WHERE schemaname = 'public'
          AND indexname = 'idx_sessions_entry'
          AND indexdef LIKE '%(entry_id)%'
    ) THEN
        RAISE EXCEPTION 'idx_sessions_entry is not defined on entry_id';
    END IF;
END;
$$;

ANALYZE library_entries;
ANALYZE play_sessions;
ANALYZE user_achievements;
ANALYZE goals;

SET LOCAL enable_seqscan = off;
EXPLAIN (COSTS OFF)
SELECT id FROM library_entries WHERE game_id = (SELECT game_id FROM test_ids);
EXPLAIN (COSTS OFF)
SELECT id FROM play_sessions WHERE entry_id = (SELECT entry_a_id FROM test_ids);
EXPLAIN (COSTS OFF)
SELECT user_id FROM user_achievements WHERE achievement_id = (
    SELECT id FROM achievements
    WHERE game_id = (SELECT game_id FROM test_ids)
    ORDER BY id LIMIT 1
);
EXPLAIN (COSTS OFF)
SELECT id FROM goals WHERE user_id = (SELECT user_a_id FROM test_ids);
EXPLAIN (COSTS OFF)
SELECT id FROM goals WHERE game_id = (SELECT game_id FROM test_ids);

ROLLBACK;

\echo 'All database API, trigger, transaction, and index checks passed.'
