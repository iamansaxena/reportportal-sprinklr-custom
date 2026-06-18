#!/usr/bin/env bash
# Backend smoke test: OAuth + dashboard 1575 + multilevel stability widget content.
# Usage:
#   ./scripts/test-stability-widget-api.sh
#   RP_BASE=http://localhost:3000 DASHBOARD_ID=1575 PROJECT=default_personal ./scripts/test-stability-widget-api.sh
# Or skip login if you already have a Bearer token:
#   RP_TOKEN='eyJ...' ./scripts/test-stability-widget-api.sh
#
# Default credentials (override with RP_USER / RP_PASSWORD):
set -euo pipefail

RP_BASE="${RP_BASE:-http://localhost:3000}"
PROJECT="${PROJECT:-default_personal}"
DASHBOARD_ID="${DASHBOARD_ID:-1575}"
RP_USER="${RP_USER:-superadmin}"
RP_PASSWORD="${RP_PASSWORD:-RpLocal2025!}"

die() { echo "ERROR: $*" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || die "jq is required (brew install jq)"

if [[ -n "${RP_TOKEN:-}" ]]; then
  TOKEN="$RP_TOKEN"
  echo "Using RP_TOKEN from environment (${#TOKEN} chars)."
else
  echo "Requesting OAuth token (POST ${RP_BASE}/uat/oauth/token, client ui:uiman)..."
  TOK_JSON=$(curl -sS --max-time 30 -u ui:uiman -X POST "${RP_BASE}/uat/oauth/token" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    --data-urlencode "grant_type=password" \
    --data-urlencode "username=${RP_USER}" \
    --data-urlencode "password=${RP_PASSWORD}" \
    --data-urlencode "scope=ui") || die "curl failed"
  TOKEN=$(echo "$TOK_JSON" | jq -r '.access_token // empty')
  if [[ -z "$TOKEN" || "$TOKEN" == "null" ]]; then
    echo "$TOK_JSON" | jq . 2>/dev/null || echo "$TOK_JSON"
    die "No access_token. Copy a Bearer token from the browser (DevTools → Network → any /api request) and run: RP_TOKEN='...' $0"
  fi
  echo "Got access_token (${#TOKEN} chars)."
fi

API="${RP_BASE}/api/v1"
AUTH=(-H "accept: application/json" -H "Authorization: Bearer ${TOKEN}")

echo
echo "=== GET dashboard ${DASHBOARD_ID} ==="
DASH_JSON=$(curl -sS --max-time 60 "${AUTH[@]}" "${API}/${PROJECT}/dashboard/${DASHBOARD_ID}") || die "dashboard curl failed"
echo "$DASH_JSON" | jq '{dashboardId, name, widgets: [.widgets[]? | {widgetId, widgetName, widgetType}]}'

WID=$(echo "$DASH_JSON" | jq -r '.widgets[]? | select(.widgetType=="testStabilityFlakiness") | .widgetId' | head -1)
if [[ -z "$WID" || "$WID" == "null" ]]; then
  echo "$DASH_JSON" | jq .
  die "No widget with widgetType testStabilityFlakiness on this dashboard."
fi
echo "Stability widget id: $WID"

echo
echo "=== GET multilevel widget (root, no attributes) ==="
ROOT_JSON=$(curl -sS --max-time 120 -G "${AUTH[@]}" "${API}/${PROJECT}/widget/multilevel/${WID}") || die "widget curl failed"
echo "$ROOT_JSON" | jq '{
  widgetType,
  leaf: .content.result.leaf,
  groupKey: .content.result.groupKey,
  groupCount: (.content.result.groups | length // 0)
}'

echo
echo "=== Sample groups (first 3) ==="
echo "$ROOT_JSON" | jq '.content.result.groups[:3] | .[] | {groupLabel, stable, flaky, transitional, failed}'

echo
echo "=== Leaf tests sample (if leaf) — launchCount / uniqueId prefix ==="
echo "$ROOT_JSON" | jq '.content.result.testStabilityFlakiness[:5] | .[] | {name, uniqueId, launchCount, transitions, flakinessPercent, stability}'

echo
echo "Done."
