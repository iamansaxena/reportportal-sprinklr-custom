#!/usr/bin/env bash
# Hybrid local development: Docker for dependencies + Traefik; fast iteration on host for UI and/or API.
#
# Usage:
#   ./scripts/local-dev-hybrid.sh ui
#       Starts core stack (same as README), stops only the UI container. Run service-ui with npm run dev.
#
#   ./scripts/local-dev-hybrid.sh full
#       Merges docker-compose.hybrid-host.yml, scales api=0 ui=0, starts everything else.
#       Traefik routes /api -> host:8585, /ui -> host:3000 via host.docker.internal.
#       Default HYBRID_API_IMAGE / HYBRID_UI_IMAGE are upstream pulls ONLY so `compose up`
#       does not try to build api/ui Dockerfiles (often broken without composed commons-dao).
#       api/ui containers never run — widget and API changes come from this repo via bootRun + npm run dev.
#
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

COMPOSE=(docker compose -f docker-compose.reportportal.yml)
MODE="${1:-ui}"

case "$MODE" in
  ui)
    echo "==> Starting ReportPortal core stack (Docker)…"
    "${COMPOSE[@]}" --profile core up -d
    echo "==> Stopping UI container (dev server will replace it)…"
    "${COMPOSE[@]}" --profile core stop ui || true
    echo ""
    echo "Core stack is up. Traefik: http://localhost:8080"
    echo ""
    echo "Start the UI on the host (HMR):"
    echo "  cd \"\$ROOT/service-ui/app\" && npm run dev"
    echo "(Ensure service-ui/app/.env has PROXY_PATH=http://127.0.0.1:8080/)"
    echo ""
    echo "Open: http://localhost:3000  — API/UAT still go through :8080 via webpack proxy."
    echo ""
    echo "IMPORTANT: The API still runs in Docker (from .env API_IMAGE). Backend/widget Java"
    echo "changes need a rebuilt API image or use './scripts/local-dev-hybrid.sh full' with host bootRun."
    ;;
  full)
    mkdir -p "${ROOT}/data/storage"
    HYBRID_BASE=(-f docker-compose.reportportal.yml -f docker-compose.hybrid-host.yml)
    if [[ "${RP_HYBRID_LINUX_DOCKER_ENGINE:-}" == "1" ]]; then
      HYBRID_BASE+=(-f docker-compose.hybrid-host.linux.yml)
      echo "    (RP_HYBRID_LINUX_DOCKER_ENGINE=1: mapping host.docker.internal via host-gateway for Linux Docker Engine)"
    fi
    HYBRID=(docker compose "${HYBRID_BASE[@]}")
    HYBRID_API_IMAGE="${HYBRID_API_IMAGE:-reportportal/service-api:5.15.1}"
    HYBRID_UI_IMAGE="${HYBRID_UI_IMAGE:-reportportal/service-ui:5.15.2}"

    run_hybrid_up() {
      API_IMAGE="${HYBRID_API_IMAGE}" UI_IMAGE="${HYBRID_UI_IMAGE}" \
        "${HYBRID[@]}" --profile core up -d --scale api=0 --scale ui=0
    }

    echo "==> Starting stack without API/UI containers (host replaces them)…"
    echo "    (Compose image refs: API_IMAGE=${HYBRID_API_IMAGE} UI_IMAGE=${HYBRID_UI_IMAGE})"
    echo "    NOTE: With --scale api=0 --scale ui=0 those images are NOT run. Your widget + API"
    echo "    changes run from source: ./gradlew bootRun (service-api) and npm run dev (service-ui)."
    echo "    Upstream defaults only satisfy Compose / avoid a failing Docker build of api/ui."

    set +e
    run_hybrid_up
    up_rc=$?
    set -e

    if [[ "${up_rc}" -ne 0 ]]; then
      echo ""
      echo "==> Compose failed (often jobs vs RabbitMQ management HTTP timing). Restarting rabbitmq + jobs…"
      API_IMAGE="${HYBRID_API_IMAGE}" UI_IMAGE="${HYBRID_UI_IMAGE}" \
        "${HYBRID[@]}" restart rabbitmq jobs
      sleep 25
      set +e
      run_hybrid_up
      up_rc=$?
      set -e
    fi

    if [[ "${up_rc}" -ne 0 ]]; then
      echo ""
      echo "Still failing. Check: docker logs reportportal-stable-jobs-1" >&2
      exit 1
    fi

    echo ""
    echo "Traefik: http://localhost:8080"
    echo "Published: Postgres 5432, RabbitMQ 5672 + management 15672, jobs 8686"
    echo "Shared storage: ${ROOT}/data/storage (same bind mount as uat/jobs)"
    echo ""
    echo "If wget host.docker.internal:8585 was refused before: recreate gateway after compose edits:"
    echo "  cd \"${ROOT}\" && docker compose -f docker-compose.reportportal.yml -f docker-compose.hybrid-host.yml up -d --force-recreate gateway"
    echo ""
    echo "1) API on host (JDK 21), from: ${ROOT}/service-api"
    echo "   mkdir -p /tmp/rp-plugins && export \\"
    echo "     SERVER_FORWARD_HEADERS_STRATEGY=NONE \\"
    echo "     RP_DB_HOST=127.0.0.1 RP_DB_PORT=5432 RP_DB_USER=rpuser RP_DB_PASS=rppass RP_DB_NAME=reportportal \\"
    echo "     RP_AMQP_HOST=127.0.0.1 RP_AMQP_USER=rabbitmq RP_AMQP_PASS=rabbitmq \\"
    echo "     RP_AMQP_APIPORT=15672 RP_AMQP_APIUSER=rabbitmq RP_AMQP_APIPASS=rabbitmq \\"
    echo "     RP_JOBS_BASEURL=http://127.0.0.1:8686 \\"
    echo "     RP_PLUGINS_ROOTDIR=/tmp/rp-plugins RP_BINARYSTORE_PATH=\"${ROOT}/data/storage\" \\"
    echo "     SPRING_PROFILES_ACTIVE=hybridhost"
    echo "   ./gradlew bootRun"
    echo "   (profile hybridhost binds 0.0.0.0:8585 — needed when lsof shows IPv6-only LISTEN;"
    echo "    Docker uses IPv4 to host.docker.internal. Keep bootRun running.)"
    echo ""
    echo "2) UI: cd \"${ROOT}/service-ui/app\" && npm run dev"
    echo "   In service-ui/app/.env set:"
    echo "     PROXY_PATH=http://127.0.0.1:8080/"
    echo "     PROXY_API_DIRECT=http://127.0.0.1:8585   # webpack proxies /api → bootRun (skips Traefik /api)"
    echo ""
    echo "To restore full Docker API/UI (uses your .env image tags):"
    echo "  cd \"${ROOT}\" && docker compose -f docker-compose.reportportal.yml --profile core up -d"
    ;;
  *)
    echo "Usage: $0 {ui|full}" >&2
    exit 1
    ;;
esac
