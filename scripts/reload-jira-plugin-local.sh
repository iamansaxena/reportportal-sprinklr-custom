#!/usr/bin/env bash
# Replace JIRA Cloud plugin in local storage and force API to reload it.
# ReportPortal caches plugins under /tmp/plugins/resolved — swapping the bucket
# file alone is not enough until the cache is cleared and API restarts.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
API_CONTAINER="${API_CONTAINER:-reportportal-stable-api-1}"
PLUGIN_JAR="${PLUGIN_JAR:-${ROOT}/JIRA Cloud-5.13.9-custom.jar}"
STORAGE_NAME="JIRA Cloud-5.13.9.jar"

if [[ ! -f "${PLUGIN_JAR}" ]]; then
  echo "Building plugin first..."
  "${ROOT}/scripts/build-jira-cloud-plugin-custom.sh"
  PLUGIN_JAR="${ROOT}/JIRA Cloud-5.13.9-custom.jar"
fi

echo "==> Copy plugin to API storage (${STORAGE_NAME})"
docker cp "${PLUGIN_JAR}" "${API_CONTAINER}:/data/storage/rp-bucket/${STORAGE_NAME}"
docker cp "${PLUGIN_JAR}" "${API_CONTAINER}:/data/storage/rp-bucket/JIRA Cloud-5.13.9-custom.jar"

echo "==> Clear cached plugin under /tmp/plugins"
docker exec "${API_CONTAINER}" sh -c \
  'rm -f "/tmp/plugins/resolved/JIRA Cloud-5.13.9.jar" && rm -rf "/tmp/plugins/resources/JIRA Cloud"'

echo "==> Restart API"
docker restart "${API_CONTAINER}"

echo "==> Wait for API health"
for _ in $(seq 1 18); do
  if curl -sf http://localhost:8080/api/health | grep -q '"status":"UP"'; then
    echo "==> API is UP. Hard-refresh the browser (tooltip cache key bumped in UI build)."
    exit 0
  fi
  sleep 5
done

echo "WARN: API health not confirmed yet; check: docker logs ${API_CONTAINER}" >&2
exit 1
