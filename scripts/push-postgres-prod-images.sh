#!/usr/bin/env bash
# Mirror Bitnami Postgres images to QA6 registry (GKE mirror.gcr.io returns 403 for bitnamilegacy/*).
set -euo pipefail

REGISTRY="${REGISTRY:-iamansaxena/reportportal-custom-sprinklr}"

mirror() {
  local src="$1"
  local dst_tag="$2"
  echo "==> ${src} -> ${REGISTRY}:${dst_tag}"
  docker pull --platform linux/amd64 "${src}"
  docker tag "${src}" "${REGISTRY}:${dst_tag}"
  docker push "${REGISTRY}:${dst_tag}"
}

mirror bitnamilegacy/postgresql:16.6.0-debian-12-r2 bitnamilegacy-postgresql-16.6.0-debian-12-r2
mirror bitnamilegacy/postgres-exporter:0.15.0-debian-12-r43 bitnamilegacy-postgres-exporter-0.15.0-debian-12-r43

echo "==> Done. Point Helm postgresql.image + postgresql.metrics.image at these tags (see docs/helm/qa6-values.yaml)."
