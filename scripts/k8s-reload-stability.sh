#!/usr/bin/env bash
# Rolling restart after local image rebuild (Rancher Desktop / k3s with imagePullPolicy IfNotPresent).
# Does NOT build images. Edit tags if you used different STABILITY_TAG when building.
#
# Usage: NAMESPACE=reportportal ./scripts/k8s-reload-stability.sh
set -euo pipefail
NS="${NAMESPACE:-reportportal}"
STABILITY_TAG="${STABILITY_TAG:-5.15.1-stability}"
UI_STABILITY_TAG="${UI_STABILITY_TAG:-5.15.2-stability}"
API_IMAGE="reportportal/service-api:${STABILITY_TAG}"
UI_IMAGE="reportportal/service-ui:${UI_STABILITY_TAG}"
MIG_IMAGE="reportportal/migrations:${STABILITY_TAG}"

API_DEP=$(kubectl -n "$NS" get deploy -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -- '-api$' | head -1)
UI_DEP=$(kubectl -n "$NS" get deploy -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -E -- '-(ui|service-ui)$' | head -1)
if [[ -z "${API_DEP}" ]]; then
  echo "No *-api deployment in namespace $NS. Set NAMESPACE=..." >&2
  exit 1
fi
echo "==> Patching $NS / $API_DEP (container api) -> $API_IMAGE"
kubectl -n "$NS" set image "deployment/$API_DEP" "api=$API_IMAGE"
if [[ -n "${UI_DEP}" ]]; then
  echo "==> Patching $NS / $UI_DEP (container ui) -> $UI_IMAGE"
  kubectl -n "$NS" set image "deployment/$UI_DEP" "ui=$UI_IMAGE" 2>/dev/null || \
    kubectl -n "$NS" set image "deployment/$UI_DEP" "service-ui=$UI_IMAGE" 2>/dev/null || true
fi
echo "==> Migrations: re-run the migrations Job manually if you changed SQL (image $MIG_IMAGE)"
echo "    Example: delete old job then helm upgrade with migrations.image.tag=$STABILITY_TAG"
kubectl -n "$NS" rollout status "deployment/$API_DEP" --timeout=5m
echo "==> OK"
