-- Local docker-compose fixes (prod DB dump + 5.15.x images)
--
-- A) golang-migrate: if schema_migrations.version was set to a custom value (e.g. 1001)
--    that does not exist in reportportal/migrations:5.15.1, the migrations container loops
--    with "read down for version 1001". Align to the latest migration in that image (5.15.1 = 112).
UPDATE schema_migrations SET version = 112, dirty = false;

-- B) API LoadPluginsJob: JUnit / Jira Cloud extensions may reference plugin JARs not present
--    in local filesystem buckets. Disabling them stops errors; ldap / ad / saml are BUILT_IN.
UPDATE integration_type SET enabled = false
WHERE name IN ('junit', 'JIRA Cloud') AND plugin_type = 'EXTENSION';
