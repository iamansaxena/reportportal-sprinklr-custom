-- Fix 6.x project roles after moving to 5.15.x (UAT / token error):
--   No enum constant com.epam.reportportal.auth.entity.project.ProjectRole.EDITOR
--
-- Some 6.0 migrations replace `project_role_enum` with only EDITOR and VIEWER.
-- 5.15 Java knows only: PROJECT_MANAGER, MEMBER, OPERATOR, CUSTOMER.
--
-- Step 1 — Reintroduce the official enum labels (safe if they already exist):
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'OPERATOR';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'CUSTOMER';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'MEMBER';
ALTER TYPE project_role_enum ADD VALUE IF NOT EXISTS 'PROJECT_MANAGER';

-- Step 2 — Remap legacy values (tune if you want EDITOR -> PROJECT_MANAGER for Leads):
UPDATE project_user SET project_role = 'MEMBER'     WHERE project_role::text IN ('EDITOR', 'editor');
UPDATE project_user SET project_role = 'CUSTOMER'   WHERE project_role::text IN ('VIEWER', 'viewer');

-- Optional: org groups (varchar column)
UPDATE groups_projects SET project_role = 'MEMBER'   WHERE UPPER(project_role) = 'EDITOR';
UPDATE groups_projects SET project_role = 'CUSTOMER' WHERE UPPER(project_role) = 'VIEWER';

-- EDITOR/VIEWER labels can remain on the PostgreSQL enum type (hard to drop); all rows
-- should use the four 5.15 names above. Restart UAT if it still caches state:
--   docker compose -f docker-compose.reportportal.yml restart uat
