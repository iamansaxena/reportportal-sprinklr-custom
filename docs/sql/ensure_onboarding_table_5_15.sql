-- The onboarding table is created in migration 53. If schema_migrations was advanced
-- without applying migrations (e.g. to stop a bad version like 1001), this table can be
-- missing while the API expects it. Safe to re-run: creates table + seed only if empty.

CREATE TABLE IF NOT EXISTS onboarding
(
    id            smallserial
        constraint onboarding_pk
            primary key,
    data          text,
    page          varchar(50) not null,
    available_from timestamp,
    available_to  timestamp
);

-- Final onboarding JSON from chain 55 → 66 → 80 → 89 (5.15 migrations)
INSERT INTO onboarding (id, data, page, available_from, available_to)
SELECT 1,
       $$[{"problem":"Issues with instance performance","link":"https://reportportal.io/docs/installation-steps/HardwareRequirements/"},{"problem":"How to configure test reporting?","link":"https://reportportal.io/docs/log-data-in-reportportal/test-framework-integration/"},{"problem":"Issues with service Analyzer","link":"https://reportportal.io/docs/issues-troubleshooting/ResolveAnalyzerKnownIssues/"},{"problem":"How to integrate ReportPortal with Jira Server?","link":"https://reportportal.io/docs/plugins/AtlassianJiraServer/"},{"problem":"How to configure TLS/SSL certificate setup?","link":"https://reportportal.io/docs/installation-steps-advanced/SetupTSLSSLInTraefik2.0.x/"},{"problem":"Questions regarding File storage options","link":"https://reportportal.io/docs/installation-steps/ReportPortal23.1FileStorageOptions/"},{"problem":"Can not find your question?","link":""}]$$::text,
       'GENERAL',
       (SELECT creation_date FROM project WHERE name = 'superadmin_personal' LIMIT 1),
       (SELECT creation_date + INTERVAL '3 days' FROM project WHERE name = 'superadmin_personal' LIMIT 1)
WHERE NOT EXISTS (SELECT 1 FROM onboarding WHERE id = 1);

-- If the 3-day window from migration is in the past, the listing query
-- (available_to >= now()) returns no rows; for a dev/restored DB, keep a valid window:
UPDATE onboarding
SET available_from = now() - INTERVAL '1 day',
    available_to   = now() + INTERVAL '365 days'
WHERE id = 1;
