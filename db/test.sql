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

SELECT * FROM api_import_owned_game(:user_a_id, 990001, 'Kompu SQL Test Game', 12.5, NULL);
SELECT api_add_play_session(:user_a_id, :entry_a_id, 'Test note for the library entry') AS note_id \gset
SELECT api_create_goal(:user_a_id, :entry_a_id, 'complete') AS goal_a_id \gset

UPDATE test_ids
SET goal_a_id = :goal_a_id,
    note_id = :note_id;

SELECT api_set_library_status(:user_a_id, :entry_a_id, 'beaten');
DO $$
BEGIN
    IF (SELECT beaten_at IS NULL FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) THEN
        RAISE EXCEPTION 'beaten_at was not set';
    END IF;
END;
$$;
SELECT api_set_library_status(:user_a_id, :entry_a_id, 'playing');
DO $$
BEGIN
    IF (SELECT beaten_at IS NULL FROM library_entries WHERE id = (SELECT entry_a_id FROM test_ids)) THEN
        RAISE EXCEPTION 'beaten_at was cleared when status changed';
    END IF;
END;
$$;

DO $$
DECLARE
    v_user_id INTEGER;
    v_entry_id INTEGER;
BEGIN
    SELECT user_a_id, entry_a_id INTO v_user_id, v_entry_id FROM test_ids;
    BEGIN
        PERFORM api_set_library_status(v_user_id, v_entry_id, 'completed');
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

SELECT api_create_goal(:user_b_id, :entry_b_id, 'complete') AS goal_b_api_id \gset
SELECT api_complete_goal(:user_b_id, :goal_b_api_id);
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
SELECT api_create_goal(:user_a_id, :beat_entry_id, 'beat') AS beat_goal_id \gset
SELECT api_complete_goal(:user_a_id, :beat_goal_id);
SELECT api_add_library_entry(:user_b_id, :beat_game_id, 'playing') AS beat_entry_b_id \gset
SELECT api_create_goal(:user_b_id, :beat_entry_b_id, 'beat') AS drop_goal_id \gset
SELECT api_drop_goal(:user_b_id, :drop_goal_id);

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
    IF NOT EXISTS (SELECT 1 FROM api_get_library(v_user_id) WHERE entry_id = v_entry_id) THEN
        RAISE EXCEPTION 'api_get_library omitted the test entry';
    END IF;
    IF (SELECT COUNT(*) FROM api_get_achievements(v_user_id, v_entry_id)) <> 3 THEN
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
    IF (SELECT goal_type FROM api_get_goal(v_user_id, (SELECT goal_a_id FROM test_ids))) <> 'complete' THEN
        RAISE EXCEPTION 'api_get_goal did not return the goal of its owner';
    END IF;

    BEGIN
        PERFORM api_get_user(-1);
        RAISE EXCEPTION 'Expected api_get_user to reject an unknown user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_get_dashboard(-1);
        RAISE EXCEPTION 'Expected api_get_dashboard to reject an unknown user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_upsert_game(990009, 'Unknown Platform', NULL, NULL, NULL, NULL, ARRAY['Windows', ' Amiga ']);
        RAISE EXCEPTION 'Expected an unknown platform to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
END;
$$;

SELECT api_upsert_game(
    990003, 'Kompu SQL Genre Reuse', NULL, NULL, NULL,
    ARRAY[' RPG ', 'Strategy', ''], ARRAY['windows', 'Windows']
) AS genre_game_id \gset
DO $$
DECLARE
    v_game_id INTEGER := (SELECT id FROM games WHERE steam_app_id = 990003);
BEGIN
    IF (SELECT COUNT(*) FROM genres WHERE name = 'RPG') <> 1 THEN
        RAISE EXCEPTION 'Game upsert created a second RPG genre';
    END IF;
    IF (SELECT ROW(array_to_string(genres, ','), array_to_string(platforms, ','))
        FROM vw_game_catalog WHERE id = v_game_id)
       IS DISTINCT FROM ROW('RPG,Strategy'::TEXT, 'Windows'::TEXT) THEN
        RAISE EXCEPTION 'Game upsert did not trim, de-duplicate and match genres and platforms';
    END IF;
END;
$$;

---------------
-- ownership --
---------------
DO $$
DECLARE
    v_ids test_ids%ROWTYPE;
    v_goal_id INTEGER;
BEGIN
    SELECT * INTO v_ids FROM test_ids;
    v_goal_id := api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'custom', 'Owned by A');

    BEGIN
        PERFORM api_set_library_status(v_ids.user_b_id, v_ids.entry_a_id, 'dropped');
        RAISE EXCEPTION 'User B set the status of an entry of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_add_play_session(v_ids.user_b_id, v_ids.entry_a_id, 'Not mine');
        RAISE EXCEPTION 'User B added a note to an entry of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_update_play_session(v_ids.user_b_id, v_ids.note_id, 'Not mine');
        RAISE EXCEPTION 'User B edited a note of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_delete_play_session(v_ids.user_b_id, v_ids.note_id);
        RAISE EXCEPTION 'User B deleted a note of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_create_goal(v_ids.user_b_id, v_ids.entry_a_id, 'beat');
        RAISE EXCEPTION 'User B created a goal on an entry of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_complete_goal(v_ids.user_b_id, v_goal_id);
        RAISE EXCEPTION 'User B completed a goal of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_drop_goal(v_ids.user_b_id, v_goal_id);
        RAISE EXCEPTION 'User B dropped a goal of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;

    IF (SELECT status FROM goals WHERE id = v_goal_id) <> 'active' THEN
        RAISE EXCEPTION 'A rejected call still changed the goal of user A';
    END IF;
    BEGIN
        PERFORM api_get_achievements(v_ids.user_b_id, v_ids.entry_a_id);
        RAISE EXCEPTION 'api_get_achievements read an entry of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_get_entry(v_ids.user_b_id, v_ids.entry_a_id);
        RAISE EXCEPTION 'api_get_entry returned an entry of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_get_play_sessions(v_ids.user_b_id, v_ids.entry_a_id);
        RAISE EXCEPTION 'api_get_play_sessions read an entry of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_get_goals(v_ids.user_b_id, v_ids.entry_a_id);
        RAISE EXCEPTION 'api_get_goals read an entry of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_get_goal(v_ids.user_b_id, v_goal_id);
        RAISE EXCEPTION 'api_get_goal returned a goal of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    IF (SELECT COUNT(*) FROM api_get_entry(v_ids.user_a_id, v_ids.entry_a_id)) <> 1 THEN
        RAISE EXCEPTION 'api_get_entry did not return the entry of its owner';
    END IF;
END;
$$;

------------------
-- custom goals --
------------------
DO $$
DECLARE
    v_ids test_ids%ROWTYPE;
    v_goal_id INTEGER;
    v_status_before TEXT;
BEGIN
    SELECT * INTO v_ids FROM test_ids;

    BEGIN
        PERFORM api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'custom');
        RAISE EXCEPTION 'Expected a custom goal without a title to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN check_violation THEN NULL;
    END;
    BEGIN
        PERFORM api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'custom', '   ');
        RAISE EXCEPTION 'Expected a custom goal with a blank title to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN check_violation THEN NULL;
    END;

    SELECT status INTO v_status_before FROM library_entries WHERE id = v_ids.entry_a_id;
    v_goal_id := api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'custom', '  Find every secret  ');
    IF (SELECT title FROM goals WHERE id = v_goal_id) <> 'Find every secret' THEN
        RAISE EXCEPTION 'Custom goal title was not trimmed';
    END IF;

    PERFORM api_complete_goal(v_ids.user_a_id, v_goal_id);
    IF (SELECT status FROM goals WHERE id = v_goal_id) <> 'achieved' THEN
        RAISE EXCEPTION 'Completing a custom goal did not achieve it';
    END IF;
    IF (SELECT status FROM library_entries WHERE id = v_ids.entry_a_id) <> v_status_before THEN
        RAISE EXCEPTION 'Completing a custom goal changed the library status';
    END IF;

    PERFORM api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'beat');
    PERFORM api_create_goal(v_ids.user_a_id, v_ids.entry_a_id, 'beat');
    IF (SELECT COUNT(*) FROM goals
        WHERE user_id = v_ids.user_a_id AND game_id = v_ids.game_id
          AND goal_type = 'beat' AND status = 'active') <> 2 THEN
        RAISE EXCEPTION 'Two active goals of the same type on one game were not allowed';
    END IF;

    IF (SELECT achieved_at IS NULL FROM goals WHERE id = v_ids.beat_goal_id) THEN
        RAISE EXCEPTION 'api_complete_goal did not set achieved_at';
    END IF;
    IF (SELECT achieved_at IS NULL FROM goals WHERE id = v_ids.goal_a_id) THEN
        RAISE EXCEPTION 'Achievement sync did not set achieved_at';
    END IF;
END;
$$;

-------------------------------------
-- beat on completed and icon sync --
-------------------------------------
SELECT api_upsert_game(
    990002, 'Kompu SQL Icon Game', 'Test Studio', NULL, NULL, ARRAY[]::TEXT[], ARRAY['Windows']
) AS icon_game_id \gset
SELECT api_add_library_entry(:user_a_id, :icon_game_id, 'playing') AS icon_entry_id \gset
SELECT api_create_goal(:user_a_id, :icon_entry_id, 'complete') AS icon_complete_goal_id \gset
CALL api_sync_game_achievements(
    :user_a_id,
    :icon_game_id,
    '[
       {"api_name":"only","name":"Only","unlocked":true,"unlocked_at":"2025-02-01T10:00:00Z",
        "icon_url":"https://example.test/only.jpg","icon_gray_url":"https://example.test/only_gray.jpg"},
       {"api_name":"no_icon","unlocked":true,"unlocked_at":"2025-02-02T10:00:00Z"}
     ]'::JSONB
);
SELECT api_create_goal(:user_a_id, :icon_entry_id, 'beat') AS icon_beat_goal_id \gset
SELECT api_complete_goal(:user_a_id, :icon_beat_goal_id);

DO $$
DECLARE
    v_game_id INTEGER := (SELECT id FROM games WHERE steam_app_id = 990002);
    v_user_id INTEGER := (SELECT user_a_id FROM test_ids);
BEGIN
    IF (SELECT status FROM library_entries WHERE user_id = v_user_id AND game_id = v_game_id) <> 'completed' THEN
        RAISE EXCEPTION 'Completing a beat goal downgraded a completed entry';
    END IF;
    IF EXISTS (
        SELECT 1 FROM goals
        WHERE user_id = v_user_id AND game_id = v_game_id
          AND (status <> 'achieved' OR achieved_at IS NULL)
    ) THEN
        RAISE EXCEPTION 'Goals on the icon game were not achieved with achieved_at';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM achievements
        WHERE game_id = v_game_id AND api_name = 'only'
          AND icon_url = 'https://example.test/only.jpg'
          AND icon_gray_url = 'https://example.test/only_gray.jpg'
    ) THEN
        RAISE EXCEPTION 'Achievement sync did not store icon URLs';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM achievements
        WHERE game_id = v_game_id AND api_name = 'no_icon'
          AND icon_url IS NULL AND icon_gray_url IS NULL
    ) THEN
        RAISE EXCEPTION 'Achievement sync did not accept a missing icon';
    END IF;
END;
$$;

----------------
-- note edits --
----------------
SELECT api_add_play_session(:user_a_id, :entry_a_id, 'Note to delete') AS delete_note_id \gset
SELECT api_update_play_session(:user_a_id, :note_id, '  Edited note  ');
SELECT api_delete_play_session(:user_a_id, :delete_note_id);

DO $$
DECLARE
    v_ids test_ids%ROWTYPE;
BEGIN
    SELECT * INTO v_ids FROM test_ids;

    IF NOT EXISTS (
        SELECT 1 FROM api_get_play_sessions(v_ids.user_a_id, v_ids.entry_a_id)
        WHERE id = v_ids.note_id AND notes = 'Edited note' AND updated_at IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Editing a note did not store trimmed text and updated_at';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM api_get_play_session(v_ids.user_a_id, v_ids.note_id)
        WHERE entry_id = v_ids.entry_a_id AND notes = 'Edited note'
    ) THEN
        RAISE EXCEPTION 'api_get_play_session did not return the note of its owner';
    END IF;
    BEGIN
        PERFORM api_get_play_session(v_ids.user_b_id, v_ids.note_id);
        RAISE EXCEPTION 'api_get_play_session returned a note of another user' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    IF (SELECT COUNT(*) FROM api_get_play_sessions(v_ids.user_a_id, v_ids.entry_a_id)) <> 1 THEN
        RAISE EXCEPTION 'Deleting a note did not remove it';
    END IF;

    BEGIN
        PERFORM api_update_play_session(v_ids.user_a_id, v_ids.note_id, '   ');
        RAISE EXCEPTION 'Expected a blank note edit to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM api_add_play_session(v_ids.user_a_id, v_ids.entry_a_id, NULL);
        RAISE EXCEPTION 'Expected a null note to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM api_delete_play_session(v_ids.user_a_id, v_ids.note_id + 1000000);
        RAISE EXCEPTION 'Expected deleting a missing note to raise' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
END;
$$;

--------------
-- sessions --
--------------
DO $$
DECLARE
    v_ids test_ids%ROWTYPE;
    v_live INTEGER;
    v_expired INTEGER;
    v_idle INTEGER;
    v_other INTEGER;
    v_found_session INTEGER;
    v_found_user INTEGER;
BEGIN
    SELECT * INTO v_ids FROM test_ids;

    v_live := api_create_session(v_ids.user_a_id, sha256('token-live'::BYTEA), repeat('x', 400));
    v_expired := api_create_session(v_ids.user_a_id, sha256('token-expired'::BYTEA), NULL);
    v_idle := api_create_session(v_ids.user_a_id, sha256('token-idle'::BYTEA), 'Idle browser');

    IF (SELECT length(user_agent) FROM sessions WHERE id = v_live) <> 300 THEN
        RAISE EXCEPTION 'api_create_session did not truncate user_agent';
    END IF;
    IF (SELECT expires_at FROM sessions WHERE id = v_live) <> now() + interval '30 days' THEN
        RAISE EXCEPTION 'api_create_session did not set a 30 day expiry';
    END IF;

    UPDATE sessions SET last_seen_at = now() - interval '1 day' WHERE id = v_live;
    SELECT s.session_id, s.user_id INTO v_found_session, v_found_user
    FROM api_get_session_user(sha256('token-live'::BYTEA)) s;
    IF v_found_session IS DISTINCT FROM v_live OR v_found_user IS DISTINCT FROM v_ids.user_a_id THEN
        RAISE EXCEPTION 'api_get_session_user did not find the live session';
    END IF;
    IF (SELECT last_seen_at FROM sessions WHERE id = v_live) <> now() THEN
        RAISE EXCEPTION 'api_get_session_user did not bump last_seen_at';
    END IF;

    UPDATE sessions SET expires_at = now() - interval '1 second' WHERE id = v_expired;
    UPDATE sessions SET last_seen_at = now() - interval '8 days' WHERE id = v_idle;
    IF EXISTS (SELECT 1 FROM api_get_session_user(sha256('token-expired'::BYTEA))) THEN
        RAISE EXCEPTION 'An expired session was still found';
    END IF;
    IF EXISTS (SELECT 1 FROM api_get_session_user(sha256('token-idle'::BYTEA))) THEN
        RAISE EXCEPTION 'An idle session was still found';
    END IF;
    IF EXISTS (SELECT 1 FROM api_get_session_user(sha256('token-unknown'::BYTEA))) THEN
        RAISE EXCEPTION 'An unknown token was found';
    END IF;
    IF (SELECT array_agg(id) FROM api_get_sessions(v_ids.user_a_id, v_live)) <> ARRAY[v_live] THEN
        RAISE EXCEPTION 'api_get_sessions did not return only the live session';
    END IF;
    IF NOT (SELECT is_current FROM api_get_sessions(v_ids.user_a_id, v_live) WHERE id = v_live) THEN
        RAISE EXCEPTION 'api_get_sessions did not mark the current session';
    END IF;

    v_other := api_create_session(v_ids.user_a_id, sha256('token-other'::BYTEA), 'Second browser');
    IF EXISTS (SELECT 1 FROM sessions WHERE id IN (v_expired, v_idle)) THEN
        RAISE EXCEPTION 'api_create_session did not remove expired sessions';
    END IF;

    BEGIN
        PERFORM api_create_session(
            v_ids.user_a_id, substring(sha256('token-short'::BYTEA) FROM 1 FOR 31), NULL
        );
        RAISE EXCEPTION 'Expected a 31 byte token hash to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN check_violation THEN NULL;
    END;
    BEGIN
        PERFORM api_delete_session(v_ids.user_b_id, v_live);
        RAISE EXCEPTION 'User B deleted a session of user A' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;

    IF api_delete_session(v_ids.user_a_id, v_live) <> v_live THEN
        RAISE EXCEPTION 'api_delete_session did not return the deleted ID';
    END IF;
    IF EXISTS (SELECT 1 FROM api_get_session_user(sha256('token-live'::BYTEA))) THEN
        RAISE EXCEPTION 'A deleted session was still found';
    END IF;

    PERFORM api_create_session(v_ids.user_b_id, sha256('token-b'::BYTEA), NULL);
    IF api_delete_user_sessions(v_ids.user_a_id) <> 1 THEN
        RAISE EXCEPTION 'api_delete_user_sessions did not delete the remaining session';
    END IF;
    IF EXISTS (SELECT 1 FROM sessions WHERE user_id = v_ids.user_a_id) THEN
        RAISE EXCEPTION 'api_delete_user_sessions left sessions behind';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM sessions WHERE user_id = v_ids.user_b_id) THEN
        RAISE EXCEPTION 'api_delete_user_sessions deleted sessions of another user';
    END IF;
END;
$$;

--------------------
-- goals by month --
--------------------
DO $$
DECLARE
    v_user_id INTEGER;
    v_entry_id INTEGER;
    v_goal_ids INTEGER[] := ARRAY[]::INTEGER[];
    v_result TEXT;
BEGIN
    v_user_id := api_upsert_user('76561198000000003', 'Database Test C', NULL);
    v_entry_id := api_add_library_entry(v_user_id, (SELECT game_id FROM test_ids), 'playing');

    FOR i IN 1..5 LOOP
        v_goal_ids := v_goal_ids || api_create_goal(v_user_id, v_entry_id, 'custom', 'Goal ' || i);
    END LOOP;
    FOR i IN 1..3 LOOP
        PERFORM api_complete_goal(v_user_id, v_goal_ids[i]);
    END LOOP;
    PERFORM api_drop_goal(v_user_id, v_goal_ids[4]);

    UPDATE goals SET achieved_at = '2026-01-05 12:00:00+00' WHERE id = v_goal_ids[1];
    UPDATE goals SET achieved_at = '2026-01-20 12:00:00+00' WHERE id = v_goal_ids[2];
    UPDATE goals SET achieved_at = '2026-03-10 12:00:00+00' WHERE id = v_goal_ids[3];

    SELECT string_agg(month || '=' || achieved, ',' ORDER BY month) INTO v_result
    FROM api_get_goals_achieved_by_month(v_user_id);
    IF v_result IS DISTINCT FROM '2026-01=2,2026-03=1' THEN
        RAISE EXCEPTION 'api_get_goals_achieved_by_month returned %', v_result;
    END IF;

    IF (SELECT array_agg(goal_id) FROM api_get_goals(v_user_id, v_entry_id))
       <> (SELECT array_agg(x ORDER BY x DESC) FROM unnest(v_goal_ids) AS x) THEN
        RAISE EXCEPTION 'api_get_goals is not ordered newest first';
    END IF;
END;
$$;

------------------
-- steam import --
------------------
DO $$
DECLARE
    v_user_id INTEGER;
    v_import RECORD;
    v_meta_game_id INTEGER;
    v_completed_entry_id INTEGER;
    v_progress RECORD;
    v_synced_at TIMESTAMPTZ;
BEGIN
    v_user_id := api_upsert_user('76561198000000004', 'Database Test D', NULL);

    SELECT * INTO v_import FROM api_import_owned_game(v_user_id, 990101, 'Import Unplayed', 0, NULL);
    IF NOT v_import.is_new THEN
        RAISE EXCEPTION 'First import was not reported as new';
    END IF;
    IF (SELECT developer IS NOT NULL OR metadata_synced_at IS NOT NULL
        FROM games WHERE id = v_import.game_id) THEN
        RAISE EXCEPTION 'Import set developer or metadata_synced_at';
    END IF;
    IF (SELECT status FROM library_entries WHERE id = v_import.entry_id) <> 'backlog' THEN
        RAISE EXCEPTION 'Import with 0 hours did not start as backlog';
    END IF;

    SELECT * INTO v_import
    FROM api_import_owned_game(v_user_id, 990102, 'Import Played', 3.5, '2026-01-10 12:00:00+00');
    IF (SELECT status FROM library_entries WHERE id = v_import.entry_id) <> 'playing' THEN
        RAISE EXCEPTION 'Import with hours did not start as playing';
    END IF;

    PERFORM api_set_library_status(v_user_id, v_import.entry_id, 'dropped');
    SELECT * INTO v_import
    FROM api_import_owned_game(v_user_id, 990102, 'Import Played', 5.0, '2026-02-10 12:00:00+00');
    IF v_import.is_new THEN
        RAISE EXCEPTION 'Second import was reported as new';
    END IF;
    IF (SELECT ROW(status, hours_played, last_played_at)
        FROM library_entries WHERE id = v_import.entry_id)
       IS DISTINCT FROM ROW('dropped'::TEXT, 5.0::NUMERIC(7, 1), '2026-02-10 12:00:00+00'::TIMESTAMPTZ) THEN
        RAISE EXCEPTION 'Second import did not update hours and last_played_at or changed the status';
    END IF;
    IF (SELECT game_title FROM api_get_library(v_user_id) LIMIT 1) <> 'Import Played' THEN
        RAISE EXCEPTION 'api_get_library did not put the last played game first';
    END IF;

    v_meta_game_id := api_upsert_game(
        990103, 'Import Meta', 'Meta Studio', DATE '2024-05-01', '1 May, 2024',
        ARRAY['Action'], ARRAY['Windows']
    );
    IF (SELECT metadata_synced_at IS NULL FROM games WHERE id = v_meta_game_id) THEN
        RAISE EXCEPTION 'api_upsert_game did not set metadata_synced_at';
    END IF;
    SELECT * INTO v_import
    FROM api_import_owned_game(v_user_id, 990103, 'Import Meta Renamed', 1, NULL);
    IF v_import.game_id <> v_meta_game_id THEN
        RAISE EXCEPTION 'Import created a second game for the same steam_app_id';
    END IF;
    IF (SELECT ROW(title, developer, array_to_string(genres, ','), array_to_string(platforms, ','))
        FROM vw_game_catalog WHERE id = v_meta_game_id)
       IS DISTINCT FROM ROW('Import Meta Renamed'::TEXT, 'Meta Studio'::TEXT, 'Action'::TEXT, 'Windows'::TEXT) THEN
        RAISE EXCEPTION 'Import changed metadata or did not update the title';
    END IF;
    IF (SELECT metadata_synced_at IS NULL FROM games WHERE id = v_meta_game_id) THEN
        RAISE EXCEPTION 'Import cleared metadata_synced_at';
    END IF;

    SELECT * INTO v_import FROM api_import_owned_game(v_user_id, 990104, 'Import Completed', 2, NULL);
    v_completed_entry_id := v_import.entry_id;
    CALL api_sync_game_achievements(
        v_user_id, v_import.game_id, '[{"api_name":"only","unlocked":true}]'::JSONB
    );
    PERFORM api_import_owned_game(v_user_id, 990104, 'Import Completed', 4, NULL);
    IF (SELECT status FROM library_entries WHERE id = v_completed_entry_id) <> 'completed' THEN
        RAISE EXCEPTION 'Import changed a completed entry';
    END IF;

    IF EXISTS (SELECT 1 FROM api_get_games_missing_metadata(v_user_id) WHERE game_id = v_meta_game_id) THEN
        RAISE EXCEPTION 'A game with metadata is listed as missing metadata';
    END IF;
    IF (SELECT array_agg(steam_app_id) FROM api_get_games_missing_metadata(v_user_id))
       IS DISTINCT FROM ARRAY[990102, 990104, 990101] THEN
        RAISE EXCEPTION 'api_get_games_missing_metadata is wrong or not ordered by hours';
    END IF;

    SELECT * INTO v_progress FROM api_get_metadata_progress(v_user_id);
    IF v_progress.games_total <> 4 OR v_progress.games_with_metadata <> 1 THEN
        RAISE EXCEPTION 'api_get_metadata_progress returned % of %',
            v_progress.games_with_metadata, v_progress.games_total;
    END IF;

    IF (SELECT steam_synced_at FROM users WHERE id = v_user_id) IS NOT NULL THEN
        RAISE EXCEPTION 'Import set steam_synced_at';
    END IF;
    v_synced_at := api_mark_user_synced(v_user_id);
    IF (SELECT steam_synced_at FROM users WHERE id = v_user_id) IS DISTINCT FROM v_synced_at THEN
        RAISE EXCEPTION 'api_mark_user_synced did not set steam_synced_at';
    END IF;

    BEGIN
        PERFORM api_import_owned_game(v_user_id, 990105, 'Negative', -1, NULL);
        RAISE EXCEPTION 'Expected negative hours to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM api_import_owned_game(v_user_id, 990105, '   ', 0, NULL);
        RAISE EXCEPTION 'Expected a blank title to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN invalid_parameter_value THEN NULL;
    END;
    BEGIN
        PERFORM api_import_owned_game(-1, 990105, 'No User', 0, NULL);
        RAISE EXCEPTION 'Expected an unknown user to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
    BEGIN
        PERFORM api_mark_user_synced(-1);
        RAISE EXCEPTION 'Expected an unknown user to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
END;
$$;

------------------
-- store assets --
------------------
DO $$
DECLARE
    v_user_id INTEGER;
    v_import RECORD;
BEGIN
    v_user_id := api_upsert_user('76561198000000005', 'Database Test E', NULL);
    SELECT * INTO v_import FROM api_import_owned_game(v_user_id, 990201, 'Assets Hashed', 1, NULL);
    PERFORM api_import_owned_game(v_user_id, 990202, 'Assets None', 0, NULL);

    IF (SELECT array_agg(steam_app_id) FROM api_get_games_missing_assets(v_user_id))
       IS DISTINCT FROM ARRAY[990201, 990202] THEN
        RAISE EXCEPTION 'New games are not listed as missing assets';
    END IF;

    PERFORM api_set_game_assets(
        990201, 'steam/apps/990201/abc/library_capsule.jpg?t=1', '  steam/apps/990201/def/header.jpg  '
    );
    IF (SELECT ROW(poster_path, header_path) FROM api_get_entry(v_user_id, v_import.entry_id))
       IS DISTINCT FROM ROW('steam/apps/990201/abc/library_capsule.jpg?t=1'::TEXT,
                            'steam/apps/990201/def/header.jpg'::TEXT) THEN
        RAISE EXCEPTION 'api_get_entry does not return the trimmed asset paths';
    END IF;

    PERFORM api_set_game_assets(990202, '', NULL);
    IF (SELECT array_agg(steam_app_id) FROM api_get_games_missing_assets(v_user_id))
       IS DISTINCT FROM ARRAY[990202] THEN
        RAISE EXCEPTION 'api_get_games_missing_assets is wrong after setting assets';
    END IF;
    IF (SELECT poster_path FROM games WHERE steam_app_id = 990202) IS NOT NULL THEN
        RAISE EXCEPTION 'A blank asset path was stored';
    END IF;

    PERFORM api_import_owned_game(v_user_id, 990201, 'Assets Hashed', 2, NULL);
    IF (SELECT poster_path FROM games WHERE steam_app_id = 990201) IS NULL THEN
        RAISE EXCEPTION 'Import cleared the asset paths';
    END IF;

    BEGIN
        PERFORM api_set_game_assets(-1, 'x', 'y');
        RAISE EXCEPTION 'Expected an unknown game to be rejected' USING ERRCODE = 'P0001';
    EXCEPTION
        WHEN no_data_found THEN NULL;
    END;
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
        'idx_sessions_user',
        'uq_users_steam_id',
        'uq_games_steam_app_id',
        'uq_genre_name',
        'uq_platform_name',
        'uq_entry',
        'uq_achievement',
        'uq_sessions_token_hash'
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
