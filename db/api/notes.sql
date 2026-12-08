CREATE OR REPLACE FUNCTION api_add_note(
    p_user_id INTEGER,
    p_entry_id INTEGER,
    p_notes TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_note_id INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_notes), '') IS NULL THEN
        RAISE EXCEPTION 'notes must not be empty' USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM library_entries
    WHERE id = p_entry_id AND user_id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Library entry % not found', p_entry_id
            USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO notes (entry_id, notes)
    VALUES (p_entry_id, BTRIM(p_notes))
    RETURNING id INTO v_note_id;

    RETURN v_note_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_update_note(
    p_user_id INTEGER,
    p_note_id INTEGER,
    p_notes TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_note_id INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_notes), '') IS NULL THEN
        RAISE EXCEPTION 'notes must not be empty' USING ERRCODE = '22023';
    END IF;

    UPDATE notes n
    SET notes = BTRIM(p_notes), updated_at = now()
    FROM library_entries le
    WHERE n.id = p_note_id
      AND le.id = n.entry_id
      AND le.user_id = p_user_id
    RETURNING n.id INTO v_note_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Note % not found', p_note_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_note_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_delete_note(
    p_user_id INTEGER,
    p_note_id INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_note_id INTEGER;
BEGIN
    DELETE FROM notes n
    USING library_entries le
    WHERE n.id = p_note_id
      AND le.id = n.entry_id
      AND le.user_id = p_user_id
    RETURNING n.id INTO v_note_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Note % not found', p_note_id USING ERRCODE = 'P0002';
    END IF;

    RETURN v_note_id;
END;
$$;

CREATE OR REPLACE FUNCTION api_get_notes(
    p_user_id INTEGER,
    p_entry_id INTEGER
)
RETURNS TABLE (
    id INTEGER,
    entry_id INTEGER,
    notes TEXT,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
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
    SELECT n.id, n.entry_id, n.notes, n.created_at, n.updated_at
    FROM notes n
    WHERE n.entry_id = p_entry_id
    ORDER BY n.created_at DESC, n.id DESC;
END;
$$;

CREATE OR REPLACE FUNCTION api_get_note(
    p_user_id INTEGER,
    p_note_id INTEGER
)
RETURNS TABLE (
    id INTEGER,
    entry_id INTEGER,
    notes TEXT,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT n.id, n.entry_id, n.notes, n.created_at, n.updated_at
    FROM notes n
    JOIN library_entries le ON le.id = n.entry_id
    WHERE le.user_id = p_user_id AND n.id = p_note_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Note % not found', p_note_id USING ERRCODE = 'P0002';
    END IF;
END;
$$;
