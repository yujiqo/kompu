CREATE OR REPLACE FUNCTION trg_set_library_milestone_dates()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'beaten' AND NEW.beaten_at IS NULL THEN
        NEW.beaten_at := now();
    END IF;

    IF NEW.status = 'completed' AND NEW.completed_at IS NULL THEN
        NEW.completed_at := now();
    END IF;

    RETURN NEW;
END;
$$;
CREATE TRIGGER set_library_milestone_dates
BEFORE INSERT OR UPDATE ON library_entries
FOR EACH ROW EXECUTE FUNCTION trg_set_library_milestone_dates();

CREATE OR REPLACE FUNCTION trg_require_all_achievements_for_completed()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_total BIGINT;
    v_unlocked BIGINT;
BEGIN
    IF NEW.status <> 'completed' THEN RETURN NEW; END IF;

    SELECT COUNT(*) INTO v_total FROM achievements
    WHERE game_id = NEW.game_id;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'Cannot mark game % completed: it has no achievements', NEW.game_id
            USING ERRCODE = '23514';
    END IF;

    SELECT COUNT(*) INTO v_unlocked FROM user_achievements ua
    JOIN achievements a ON a.id = ua.achievement_id
    WHERE ua.user_id = NEW.user_id AND a.game_id = NEW.game_id;

    IF v_unlocked <> v_total THEN
        RAISE EXCEPTION 'Cannot mark game % completed: user has unlocked % of % achievements', NEW.game_id, v_unlocked, v_total
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;
CREATE TRIGGER require_all_achievements_for_completed
BEFORE INSERT OR UPDATE ON library_entries
FOR EACH ROW EXECUTE FUNCTION trg_require_all_achievements_for_completed();
