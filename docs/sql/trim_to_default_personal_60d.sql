-- Trim a restored ReportPortal database for local development:
--   1) Keep only project named 'default_personal' (all other projects removed).
--   2) For that project, keep only launches with start_time within the last 60 days
--      (older launches and all dependent data are removed).
--
-- SAFETY: Run only against a disposable copy (never production). Stop API/jobs or use
--         maintenance mode so nothing writes during the trim.
-- STORAGE: This script does not delete files in binary storage (MinIO/S3/FS); the job
--          service or a separate storage GC may be needed to reclaim space.
--
-- Optional: wrap in a single transaction (BEGIN; ... COMMIT;) for an atomic run;
--           on very large DBs, long deletes may be better in batches (omit BEGIN/COMMIT).
--
-- Adjust the retention window by changing the INTERVAL (e.g. '90 days').

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- 1) Remove widget / health-check materialized views (per-project; safe to drop;
--    ReportPortal can recreate when dashboards are opened / materialized widgets run).
-- ---------------------------------------------------------------------------
DO
$$
    DECLARE
        r RECORD;
    BEGIN
        FOR r IN
            SELECT format('public.%I', c.relname) AS fqname
            FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND c.relkind = 'm'
              AND (c.relname LIKE 'widget\_%' ESCAPE '\'
                  OR c.relname LIKE 'hct\_%' ESCAPE '\')
            LOOP
                EXECUTE 'DROP MATERIALIZED VIEW IF EXISTS ' || r.fqname || ' CASCADE';
            END LOOP;
    END
$$;

-- ---------------------------------------------------------------------------
-- 2) Resolve target project
-- ---------------------------------------------------------------------------
DO
$$
    DECLARE
        n int;
    BEGIN
        SELECT count(*) INTO n FROM project WHERE name = 'default_personal';
        IF n = 0 THEN
            RAISE EXCEPTION 'No project with name %', 'default_personal';
        END IF;
        IF n > 1 THEN
            RAISE EXCEPTION 'Multiple projects named % (expected one)', 'default_personal';
        END IF;
    END
$$;

-- ---------------------------------------------------------------------------
-- 3) Purge other projects: attachments are not always FK-cascade from project, so
--    delete by project_id first, then the project row.
-- ---------------------------------------------------------------------------
DELETE
FROM attachment
WHERE project_id IN (SELECT id FROM project WHERE name <> 'default_personal');

DELETE
FROM project
WHERE name <> 'default_personal';

-- ---------------------------------------------------------------------------
-- 4) Trim default_personal to last 60 days of launches (by launch.start_time)
--    Remove attachments pointing at old items/launches, then old launches
--    (CASCADE removes test items, logs, etc.)
-- ---------------------------------------------------------------------------
DO
$$
    DECLARE
        pid      bigint;
        cutoff   timestamp;
    BEGIN
        SELECT id INTO pid FROM project WHERE name = 'default_personal' LIMIT 1;
        -- Compare using DB session time; use AT TIME ZONE if you need a fixed zone
        cutoff := (CURRENT_TIMESTAMP - INTERVAL '60 days');
        RAISE NOTICE 'default_personal project_id=%, removing launches with start_time < % (UTC/server time as stored)', pid, cutoff;

        DELETE FROM attachment
        WHERE item_id IN (SELECT item_id
                          FROM test_item
                          WHERE launch_id IN (SELECT id
                                              FROM launch
                                              WHERE project_id = pid
                                                AND start_time < cutoff));

        DELETE FROM attachment
        WHERE launch_id IN (SELECT id
                            FROM launch
                            WHERE project_id = pid
                              AND start_time < cutoff);

        DELETE
        FROM launch
        WHERE project_id = pid
          AND start_time < cutoff;
    END
$$;

-- ---------------------------------------------------------------------------
-- 5) Update planner stats; optional heavy reclaim: VACUUM (FULL) ANALYZE; (takes a lock)
-- ---------------------------------------------------------------------------
ANALYZE;
