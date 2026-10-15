DROP FUNCTION IF EXISTS fn_set_completion_date() CASCADE;
DROP FUNCTION IF EXISTS fn_set_updated_at() CASCADE;

CREATE OR REPLACE FUNCTION fn_set_completion_date()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status NOT IN ('completed', 'finished') AND NEW.status IN ('completed', 'finished') THEN
        IF NEW.date_completed IS NULL THEN
            NEW.date_completed := now();
        END IF;
        IF NEW.completion_percent < 100 THEN
            NEW.completion_percent := 100;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_set_completion_date
BEFORE UPDATE ON library_entries
FOR EACH ROW
EXECUTE FUNCTION fn_set_completion_date();

CREATE OR REPLACE FUNCTION fn_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

ALTER TABLE library_entries
ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ;

CREATE TRIGGER trg_set_updated_at
BEFORE UPDATE ON library_entries
FOR EACH ROW
EXECUTE FUNCTION fn_set_updated_at();
