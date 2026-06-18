#!/usr/bin/env bash
# Build custom JIRA Cloud plugin (ERROR/FATAL logs + richer getIssue tooltip fields).
# Publishes patched commons + commons-dao to ~/.m2, then assembles shadow JAR.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLUGIN_DIR="${ROOT}/plugin-bts-jira-cloud"
COMMONS_DIR="${ROOT}/commons"
DAO_DIR="${ROOT}/commons-dao"
JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 21 2>/dev/null || true)}"
export JAVA_HOME

echo "==> publish commons (Ticket DTO) to mavenLocal"
(cd "${COMMONS_DIR}" && ./gradlew clean publishToMavenLocal -x test)

echo "==> publish commons-dao (error/fatal log query) to mavenLocal"
(cd "${DAO_DIR}" && ./gradlew clean publishToMavenLocal -x test)

echo "==> build JIRA Cloud plugin shadow JAR"
(cd "${PLUGIN_DIR}" && ./gradlew clean shadowJar -x test)

JAR_PATH="$(find "${PLUGIN_DIR}/build/libs" -maxdepth 1 -name '*.jar' ! -name '*-plain.jar' | head -1)"
if [[ -z "${JAR_PATH}" ]]; then
  echo "ERROR: plugin JAR not found under ${PLUGIN_DIR}/build/libs" >&2
  exit 1
fi

DEST_NAME="JIRA Cloud-5.13.9-custom.jar"
DEST="${ROOT}/${DEST_NAME}"
cp "${JAR_PATH}" "${DEST}"

echo "==> Built ${DEST}"
echo "==> Local compose: copy to API plugin storage (e.g. data/storage/rp-bucket/) and re-upload in Administration → Plugins."
echo "==> QA6: upload to prod plugin bucket; restart reportportal-api if JAR replaced on running pods."
