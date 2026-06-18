#!/usr/bin/env bash
# Install or upgrade ReportPortal with stability image overrides (run after k8s-build-stability.sh).
# Usage: NAMESPACE=reportportal RELEASE=reportportal ./scripts/k8s-helm-stability.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/kubernetes-helm/reportportal"

NAMESPACE="${NAMESPACE:-reportportal}"
RELEASE="${RELEASE:-reportportal}"
VALUES_STABILITY="$ROOT/k8s-stability-image-overrides.yaml"

if ! command -v helm &>/dev/null; then
  echo "helm not found; install Helm 3" >&2
  exit 1
fi

echo "==> helm dependency update (may require network)"
helm dependency update

echo "==> helm upgrade --install $RELEASE in namespace $NAMESPACE"
kubectl create namespace "$NAMESPACE" 2>/dev/null || true

helm upgrade --install "$RELEASE" . \
  --namespace "$NAMESPACE" \
  -f values.yaml \
  -f "$VALUES_STABILITY" \
  --wait --timeout=30m

echo "==> OK. kubectl get pods -n $NAMESPACE"
kubectl get pods -n "$NAMESPACE"
