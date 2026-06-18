#!/usr/bin/env bash
# Roll out a new service-ui image to QA6 production (spr-ops).
# Prerequisite: image pushed to Docker Hub (see scripts/push-ui-prod-image.sh).
set -euo pipefail

REGISTRY="${REGISTRY:-iamansaxena/reportportal-custom-sprinklr}"
UI_TAG="${UI_TAG:-service-ui-5.15.2.1-custom}"
NAMESPACE="${KUBE_NAMESPACE:-spr-ops}"
UI_IMAGE="${REGISTRY}:${UI_TAG}"

echo "==> Rolling UI to ${UI_IMAGE} in namespace ${NAMESPACE}"

kubectl set image "deploy/reportportal-ui" -n "${NAMESPACE}" \
  "ui=${UI_IMAGE}"

kubectl rollout restart "deploy/reportportal-ui" -n "${NAMESPACE}"

kubectl rollout status "deploy/reportportal-ui" -n "${NAMESPACE}" --timeout=5m

kubectl get pods -n "${NAMESPACE}" -l app=reportportal,component=ui -o wide

echo "==> Done. Hard-refresh https://reportportal.sprinklr.com and verify Jira tooltip + Post Issue (see docs/PRODUCTION_DEPLOYMENT.md §5.15.2.1)."
