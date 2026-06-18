-- UAT (service-authorization) fails to start with:
--   RuntimeException: SAML Integration Type not found
-- when `integration_type` has no row with name = 'saml' (RelyingPartyBuilder, 5.15.x).
--
-- A clean ReportPortal database also has built-in types `ldap` and `ad` (see migrations
-- `3_default_data` + `7_auth_integration`). If those are missing, insert them too
-- so other auth code paths and `/uat/info` stay consistent.
--
-- Run: psql … -f fix_missing_saml_integration_type.sql
-- Then: docker compose -f docker-compose.reportportal.yml restart uat
--
-- Inserts are idempotent. They only register *types*; they do not add LDAP/SAML
-- *providers* (those live in `integration`).

INSERT INTO integration_type (enabled, name, auth_flow, creation_date, group_type, plugin_type)
SELECT TRUE, 'ldap', 'LDAP', now(), 'AUTH', 'BUILT_IN'
WHERE NOT EXISTS (SELECT 1 FROM integration_type WHERE name = 'ldap');

INSERT INTO integration_type (enabled, name, auth_flow, creation_date, group_type, plugin_type)
SELECT TRUE, 'ad', NULL, now(), 'AUTH', 'BUILT_IN'
WHERE NOT EXISTS (SELECT 1 FROM integration_type WHERE name = 'ad');

INSERT INTO integration_type (enabled, name, auth_flow, creation_date, group_type, plugin_type)
SELECT TRUE, 'saml', NULL, now(), 'AUTH', 'BUILT_IN'
WHERE NOT EXISTS (SELECT 1 FROM integration_type WHERE name = 'saml');

-- -------------------------------------------------------------------------
-- If UAT then fails with: EntityNotFoundException: superadmin not found
-- (AdminPasswordInitializer requires login = 'superadmin'), your copy of
-- the database may have renamed the default admin (e.g. admin@reportportal.internal).
-- Point ONE administrator account at the expected login (adjust WHERE if needed):
--
--   UPDATE users SET login = 'superadmin' WHERE id = 1;
--
-- Re-use RP_INITIAL_ADMIN_PASSWORD in compose / .env to set the first-boot password
-- if metadata still marks the account as never having logged in.
-- -------------------------------------------------------------------------
