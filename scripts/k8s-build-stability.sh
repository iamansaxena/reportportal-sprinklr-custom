#!/usr/bin/env bash
# Build custom API (with ../commons-dao), UI, migrations; tag for local/Rancher k3s.
# Prerequisites: Docker daemon running, git submodule api-registry in service-api (for OpenAPI build).
#
# Env (optional):
#   USE_HOST_GRADLE_API_JAR=1   — host ./gradlew bootJar then Dockerfile.service-api.local-jar (recommended).
#   USE_PREBUILT_UI=1          — host npm ci + npm run build in service-ui/app, then Dockerfile.prebuilt (avoids webpack-in-Docker / BuildKit rpc EOF).
#   SKIP_SERVICE_API=1         — skip API image (e.g. already built).
#   SKIP_SERVICE_UI=1          — skip UI image (long webpack; retry alone if Docker EOF).
#   SKIP_MIGRATIONS=1          — skip migrations image.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${SKIP_SERVICE_API:-}" != "1" ]]; then
  echo "==> Init submodules (api-registry required for service-api build)"
  ( cd "$ROOT/service-api" && git submodule update --init --recursive )
fi

STABILITY_TAG="${STABILITY_TAG:-5.15.1-stability}"
UI_STABILITY_TAG="${UI_STABILITY_TAG:-5.15.2-stability}"

if [[ "${SKIP_SERVICE_API:-}" != "1" ]]; then
  # Optional: build exec JAR on host (Java 21), then pack with Dockerfile.service-api.local-jar — avoids stale Gradle-in-Docker layers and matches official package layout (ta.reportportal.*).
  SERVICE_API_DOCKERFILE="${SERVICE_API_DOCKERFILE:-Dockerfile.service-api}"
  if [[ "${USE_HOST_GRADLE_API_JAR:-}" == "1" ]]; then
    SERVICE_API_DOCKERFILE="Dockerfile.service-api.local-jar"
    export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 21)}"
    echo "==> Host Gradle bootJar (requires JDK 21; JAVA_HOME=$JAVA_HOME)"
    ( cd "$ROOT/service-api" && ./gradlew bootJar --no-build-cache -x test -Dorg.gradle.project.version="$STABILITY_TAG" )
  fi

  echo "==> Building $ROOT/$SERVICE_API_DOCKERFILE -> reportportal/service-api:$STABILITY_TAG"
  docker build -f "$ROOT/$SERVICE_API_DOCKERFILE" -t "reportportal/service-api:$STABILITY_TAG" \
    --build-arg "APP_VERSION=$STABILITY_TAG" "$ROOT"
else
  echo "==> SKIP_SERVICE_API=1 — skipping API image"
fi

if [[ "${SKIP_SERVICE_UI:-}" != "1" ]]; then
  echo "==> Building service-ui -> reportportal/service-ui:$UI_STABILITY_TAG"
  if [[ "${USE_PREBUILT_UI:-}" == "1" ]]; then
    echo "==> USE_PREBUILT_UI=1 — host webpack in service-ui/app, then Docker image from Dockerfile.prebuilt"
    ( cd "$ROOT/service-ui/app" && npm ci --legacy-peer-deps && npm run build )
    docker build -f "$ROOT/service-ui/Dockerfile.prebuilt" -t "reportportal/service-ui:$UI_STABILITY_TAG" \
      --build-arg "APP_VERSION=$UI_STABILITY_TAG" "$ROOT/service-ui"
  else
    docker build -t "reportportal/service-ui:$UI_STABILITY_TAG" "$ROOT/service-ui"
  fi
else
  echo "==> SKIP_SERVICE_UI=1 — skipping service-ui image"
fi

if [[ "${SKIP_MIGRATIONS:-}" != "1" ]]; then
  echo "==> Building migrations -> reportportal/migrations:$STABILITY_TAG"
  docker build -t "reportportal/migrations:$STABILITY_TAG" "$ROOT/migrations"
else
  echo "==> SKIP_MIGRATIONS=1 — skipping migrations image"
fi

echo "==> Done. Images are available to Rancher Desktop / k3s if using the default docker driver."
echo "    reportportal/service-api:$STABILITY_TAG"
echo "    reportportal/service-ui:$UI_STABILITY_TAG"
echo "    reportportal/migrations:$STABILITY_TAG"
