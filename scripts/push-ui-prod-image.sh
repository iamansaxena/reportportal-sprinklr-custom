#!/usr/bin/env bash
# Build service-ui for linux/amd64 and push to QA6 production registry.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REGISTRY="${REGISTRY:-iamansaxena/reportportal-custom-sprinklr}"
UI_TAG="${UI_TAG:-service-ui-5.15.2.1-custom}"
APP_VERSION="${APP_VERSION:-5.15.2.1-custom}"
BUILDER="${BUILDX_BUILDER:-amd64builder}"

cd "${ROOT}/service-ui/app"
echo "==> npm run build"
npm run build

cd "${ROOT}"
echo "==> docker buildx build --platform linux/amd64 -> ${REGISTRY}:${UI_TAG}"
docker buildx build --builder "${BUILDER}" --platform linux/amd64 \
  -f service-ui/Dockerfile.prebuilt \
  --build-arg APP_VERSION="${APP_VERSION}" \
  -t "${REGISTRY}:${UI_TAG}" \
  --push \
  service-ui

echo "==> Pushed ${REGISTRY}:${UI_TAG}"
echo "==> On bastion/master, run: ./scripts/prod-rollout-ui-chc-fix.sh"
