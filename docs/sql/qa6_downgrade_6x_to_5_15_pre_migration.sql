-- QA6 / 6.x → stable 5.15.1-custom pre-migration compatibility
--
-- RUN ONLY ON STAGING RESTORE FIRST. Take pg_dumpall before applying on any environment.
-- See docs/QA6_DB_MIGRATION_5_15_DOWNGRADE.md and docs/QA6_MIGRATION_SPECIFIC_CHANGES.md
--
-- QA6 production baseline (2026-06-16 survey):
--   schema_migrations: version=1001, dirty=false
--   DB size: ~195 GB
--   onboarding table: MISSING
--   project: has organization_id (6.x); missing creation_date, project_type
--   groups / groups_projects: present (6.x org model)
--
-- =============================================================================
-- STEP 0 — Record baseline (manual, do not commit secrets)
-- =============================================================================
-- SELECT version, dirty FROM schema_migrations;
-- SELECT pg_size_pretty(pg_database_size('reportportal'));
-- SELECT column_name FROM information_schema.columns WHERE table_name = 'project' ORDER BY 1;
-- SELECT to_regclass('public.onboarding');
-- SELECT COUNT(*) FROM groups;
-- =============================================================================
-- STEP 1 — UAT project column compatibility (5.15 authorization JPA)
-- =============================================================================
-- From docs/sql/fix_project_columns_for_5_15_uat.sql
ALTER TABLE project ADD COLUMN IF NOT EXISTS creation_date timestamp without time zone;
UPDATE project SET creation_date = created_at WHERE creation_date IS NULL AND created_at IS NOT NULL;
UPDATE project SET creation_date = now() WHERE creation_date IS NULL;
ALTER TABLE project ALTER COLUMN creation_date SET DEFAULT now();
ALTER TABLE project ALTER COLUMN creation_date SET NOT NULL;

ALTER TABLE project ADD COLUMN IF NOT EXISTS project_type varchar(32);
UPDATE project SET project_type = 'PERSONAL'
  WHERE (name LIKE '%_personal' OR name IN ('default_personal', 'superadmin_personal'))
    AND (project_type IS NULL OR project_type = '');
UPDATE project SET project_type = 'INTERNAL' WHERE project_type IS NULL OR project_type = '';
ALTER TABLE project ALTER COLUMN project_type SET NOT NULL;

-- =============================================================================
-- STEP 2 — Onboarding table (migration 53 in 5.15.1) — REQUIRED on QA6
-- =============================================================================
-- QA6 confirmed missing. Run the full script in psql BEFORE steps 1/3 if UAT
-- backfill needs project.creation_date from superadmin_personal:
--   \i docs/sql/ensure_onboarding_table_5_15.sql
-- Or run STEP 1 first, then ensure_onboarding (onboarding seed uses creation_date).

-- =============================================================================
-- STEP 3 — Project roles: 6.x EDITOR/VIEWER → 5.15 classic roles
-- =============================================================================
-- From docs/sql/fix_6x_editor_viewer_project_roles.sql
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'OPERATOR';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'CUSTOMER';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'MEMBER';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'PROJECT_MANAGER';

UPDATE project_user SET project_role = 'MEMBER'
  WHERE project_role::text IN ('EDITOR', 'editor');
UPDATE project_user SET project_role = 'CUSTOMER'
  WHERE project_role::text IN ('VIEWER', 'viewer');

UPDATE groups_projects SET project_role = 'MEMBER'
  WHERE UPPER(project_role) = 'EDITOR';
UPDATE groups_projects SET project_role = 'CUSTOMER'
  WHERE UPPER(project_role) = 'VIEWER';

-- =============================================================================
-- STEP 3b — owned_entity.locked (official migration 112; required by 5.15 API dashboards)
-- =============================================================================
-- 6.x at schema_migrations=1001 often lacks this column. If you set version=113 without
-- running golang-migrate, apply this explicitly:
ALTER TABLE owned_entity ADD COLUMN IF NOT EXISTS locked BOOLEAN DEFAULT FALSE;

-- =============================================================================
-- STEP 4 — schema_migrations alignment (ADJUST AFTER STAGING VALIDATION)
-- =============================================================================
-- Official reportportal/migrations:5.15.1 ships migrations 1..112.
-- This fork adds 113_test_stability_flakiness_widget (no DDL).
--
-- ONLY run when golang-migrate would succeed and schema matches 5.15.1+113:
-- UPDATE schema_migrations SET version = 113, dirty = false;
--
-- QA6 live value is 1001 (invalid for reportportal/migrations:5.15.1). After
-- compatibility SQL and successful 5.15.1-custom staging deploy, set 113:
-- UPDATE schema_migrations SET version = 113, dirty = false;
--
-- Do NOT set 112 if using this fork's stability/flakiness widget (migration 113).
--
-- 6.x-only objects (groups, organization_id on project): leave in place unless
-- staging startup fails — 5.15 services typically ignore unused columns/tables.

-- =============================================================================
-- STEP 5 — Optional: disable extension plugins missing from S3 bucket
-- =============================================================================
-- From docs/sql/fix_local_api_and_migrations.sql section B (tune names for QA6)
-- UPDATE integration_type SET enabled = false
-- WHERE name IN ('junit', 'JIRA Cloud') AND plugin_type = 'EXTENSION'
--   AND enabled = true;

-- =============================================================================
-- STEP 6 — Post-SQL verification
-- =============================================================================
-- SELECT version, dirty FROM schema_migrations;
-- SELECT column_name FROM information_schema.columns WHERE table_name = 'project' AND column_name IN ('creation_date','project_type');
-- SELECT DISTINCT project_role FROM project_user;
-- SELECT to_regclass('public.onboarding');
