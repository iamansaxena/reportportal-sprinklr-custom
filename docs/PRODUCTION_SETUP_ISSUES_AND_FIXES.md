# ReportPortal: local / production setup — issues and fixes

This document records problems we hit when running **official 5.15.x images** with a **restored production database** and **Docker Compose**, and the fixes applied. Use it for **production cutover** validation and onboarding of new environments.

> **Note:** In Kubernetes, the same services exist as “pods”; in Compose they are **containers**. Health checks and logs are equivalent.

---

## 1. Database migration version out of range (`schema_migrations`)

**Symptom:** `migrations` container restarts, logs show  
`error: no migration found for version 1001: read down for version 1001`.

**Cause:** The DB was marked at a custom migration version (e.g. from TMS or a manual `migrate` state) that does not exist in the `reportportal/migrations` image for your release (e.g. 5.15.1 ships files up to **112** only).

**Fix (after confirming schema already matches the target release):** Align the golang-migrate version with the **highest** migration in that image, e.g.:

```sql
UPDATE schema_migrations SET version = 112, dirty = false;
```

**Script reference:** `docs/sql/fix_local_api_and_migrations.sql` (comments + related updates).

**Production:** Prefer restoring from a backup taken **at the same RP version** you deploy, or run a controlled migration path, instead of hand-editing `schema_migrations`.

---

## 2. “Forced” migration version without running migrations

**Symptom:** API errors like `relation "public.onboarding" does not exist` for `/api/v1/onboarding?...` (error code 5000 / SQL in message).

**Cause:** Bumping `schema_migrations` without actually applying the SQL left objects missing (e.g. `onboarding` is created in migration **53**).

**Fix:** Create missing objects to match the release, or re-run real migrations from a clean baseline. For `onboarding` we added the table and seed row.

**Script reference:** `docs/sql/ensure_onboarding_table_5_15.sql`

---

## 3. Filesystem / multi-bucket storage: `prj-plugins` missing

**Symptom:** API logs: `org.jclouds.blobstore.ContainerNotFoundException: prj-plugins not found` (often every ~10s from `LoadPluginsJob`).

**Cause:** On `DATASTORE_TYPE=filesystem`, each logical “bucket” is a directory. Only e.g. `prj-keystore` existed; plugins use `prj-plugins`.

**Fix:** On the **shared** storage volume used by `api` (and related jobs), create the directory (same style as existing buckets, e.g. `750` or matching `prj-keystore`):

- Path pattern: under the mount, e.g. `/data/storage/prj-plugins`

---

## 4. Extension plugins (JUnit, Jira) without binaries in storage

**Symptom:** After `prj-plugins` exists: `ReportPortalException: Unable to load binary data` / `Unable to find file` in `LoadPluginsJob`.

**Cause:** `integration_type` rows for extensions reference plugin paths in the blob store, but the JARs were never present (typical after a DB restore without the same file store).

**Fix (dev / until binaries are present):** Disable those types in the DB, or copy the JARs into the correct bucket keys. **Built-in** auth (LDAP, AD, SAML) does not depend on this.

**Script reference:** `docs/sql/fix_local_api_and_migrations.sql` (section B).

---

## 5. UAT / authorization service and `project` table columns

**Symptom:** UAT errors: `column p1_0.creation_date does not exist` (or similar) on `project`.

**Cause:** Schema from 6.x / org-style migrations can differ from what **service-authorization 5.15** maps (expects `creation_date`, `project_type` in some cases).

**Fix:** Add and backfill compatibility columns. See `docs/sql/fix_project_columns_for_5_15_uat.sql`.

---

## 6. Service UI: auth plugins not opening (console error)

**Symptom:** `Uncaught TypeError: Cannot read properties of undefined (reading 'name')` when clicking **LDAP** / **AD** on Installed plugins; `installedPluginsSubPageHandler` in stack.

**Cause:** BUILT_IN auth types often have **no** `details` object in the API response; code used `pageData.details.name` without guarding `details`.

**Fix (code):** `pageData.details?.name || pageData.name` in the installed plugins tab handler (see `service-ui/.../installedTab/installedTab.jsx`).

**Also (code):** Instances section for integrations used Redux “enabled” only; we added a fallback from the selected integration’s enabled flag so the “Add integration” area still shows when Redux/plugin list is edge-case empty.

---

## 7. User / issue photos (`/api/v1/data/photo`, thumbnails)

**Symptom:** 500/404 for `GET .../data/photo?at=...` or missing plugin / issue type images in the UI.

**Cause (typical):** No binary in storage for that `at` (avatar), or no issue-type image until uploaded; storage layout must be consistent with the `DATASTORE_*` / filesystem buckets.

**Resolution in our run:** Uploading the expected **issue type** image (and ensuring user/photo data exists where required) resolved the photo-related errors after the storage/DB alignment above.

---

## 8. “Container / pod” health check (what to look for in prod)

| Check | OK | Investigate if |
|--------|----|----------------|
| `docker ps` (or k8s `get pods`) | All RP services **Up** / **Running**, **healthy** | Restart loop, not ready |
| `migrations` (Compose) | **Exited (0)** after deploy | Stuck restarting → migration version / DB |
| API logs | No repeating `ContainerNotFound` / `LoadPluginsJob` file errors | Missing buckets or missing plugin binaries |
| UAT | No `creation_date` SQL errors | Schema mismatch, wrong DB, or old UAT image vs DB |
| **Transient** during single-node restarts | Short DB pool timeouts in **jobs** when Postgres/dependencies restart | Continuous pool exhaustion → connection limits, network policies |

**Observed in testing:** One-off `jobs` JDBC timeouts and Postgres “connection to client lost” / auth timeouts can happen **during** dependency restarts (e.g. DB or search); if they **stop** after everything is healthy, treat as transient. If they continue, check Postgres max connections, network, and that all services use the same DB and credentials.

**API `Unable to delete file`:** Can appear when a client deletes an attachment that is already gone from storage; monitor frequency only.

---

## 9. Rebuild UI after `service-ui` code changes

```bash
cd /path/to/reportportal-stable
docker compose -f docker-compose.reportportal.yml build ui
docker compose -f docker-compose.reportportal.yml up -d ui
```

Then **hard-refresh** the browser so the new JS bundle loads.

---

## 10. Related SQL files (quick index)

| File | Purpose |
|------|--------|
| `docs/sql/fix_local_api_and_migrations.sql` | `schema_migrations` + disable missing extension plugins |
| `docs/sql/ensure_onboarding_table_5_15.sql` | `onboarding` table + row |
| `docs/sql/fix_project_columns_for_5_15_uat.sql` | UAT-compatible `project` columns |

---

## Next: widget customisation

No blocking container-level errors were found **at steady state** after the fixes above. Transient connection noise during restarts is expected in a single-node dev stack. Proceed with the **attributeTestStability** (or your chosen) widget work per `docs/WIDGET_DESIGN.md` / `docs/WIDGET_PRD.md`.
