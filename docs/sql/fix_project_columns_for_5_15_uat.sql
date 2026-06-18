-- 5.15 `service-authorization` maps the `Project` entity to `creation_date` and `project_type`.
-- Organization migrations (5.15+ / 6.x) may rename to `created_at` and omit `project_type`,
-- which breaks UAT on login with:
--   ERROR: column p1_0.creation_date does not exist
--
-- Add compatibility columns and backfill (safe to re-run if columns already exist):
ALTER TABLE project ADD COLUMN IF NOT EXISTS creation_date timestamp without time zone;
UPDATE project SET creation_date = created_at WHERE creation_date IS NULL;
ALTER TABLE project ALTER COLUMN creation_date SET DEFAULT now();
ALTER TABLE project ALTER COLUMN creation_date SET NOT NULL;

ALTER TABLE project ADD COLUMN IF NOT EXISTS project_type varchar(32);
UPDATE project SET project_type = 'PERSONAL' WHERE (name LIKE '%_personal' OR name IN ('default_personal', 'superadmin_personal')) AND (project_type IS NULL OR project_type = '');
UPDATE project SET project_type = 'INTERNAL' WHERE project_type IS NULL OR project_type = '';
ALTER TABLE project ALTER COLUMN project_type SET NOT NULL;
