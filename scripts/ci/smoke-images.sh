#!/usr/bin/env bash
# Smoke-test locally available DCG images. Used by .github/workflows/publish-images.yml and
# runnable on a developer machine (macOS ARM64, WSL2 amd64).
#
# Usage:
#   scripts/ci/smoke-images.sh [--cli <image-ref>] [--service <image-ref>]
#
# At least one image is required. The image must already be present locally (docker build
# --load or docker pull). Run from anywhere; contracts/ is taken from this repository.
#
# contract-cli:     --help exits 0; check-compat orders.created v1->v2 exits 0 (PASS) and
#                   v2->v1 exits 1 (FAIL). contracts/ is mounted read-only.
# contract-service: started with the settings of docker-compose.sqlite.yml (no Postgres),
#                   /actuator/health must report UP within SERVICE_TIMEOUT_SECONDS (default 90),
#                   and the log must contain exactly one evidence-auth WARN line.
set -euo pipefail

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

CLI_IMAGE=""
SERVICE_IMAGE=""
SERVICE_TIMEOUT_SECONDS="${SERVICE_TIMEOUT_SECONDS:-90}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --cli)
      CLI_IMAGE="${2:?--cli needs an image reference}"
      shift 2
      ;;
    --service)
      SERVICE_IMAGE="${2:?--service needs an image reference}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$CLI_IMAGE" ] && [ -z "$SERVICE_IMAGE" ]; then
  echo "Give at least one of --cli <image> or --service <image>." >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONTRACTS_DIR="$REPO_ROOT/contracts"
if [ ! -f "$CONTRACTS_DIR/orders.created/v1.json" ] || [ ! -f "$CONTRACTS_DIR/orders.created/v2.json" ]; then
  echo "Expected contracts/orders.created/v1.json and v2.json under $REPO_ROOT" >&2
  exit 2
fi

FAILURES=0

pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*" >&2; FAILURES=$((FAILURES + 1)); }

# Runs the CLI image and prints its output. Returns the container's exit code.
run_cli() {
  docker run --rm \
    --security-opt no-new-privileges:true \
    --cap-drop ALL \
    -v "$CONTRACTS_DIR:/work/contracts:ro" \
    "$CLI_IMAGE" "$@"
}

smoke_cli() {
  echo "== contract-cli: $CLI_IMAGE ($(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$CLI_IMAGE"))"
  local rc output

  set +e
  output="$(run_cli --help 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    pass "contract-cli --help exited 0"
  else
    echo "$output" >&2
    fail "contract-cli --help exited $rc (expected 0)"
  fi

  set +e
  output="$(run_cli check-compat \
    --base contracts/orders.created/v1.json \
    --candidate contracts/orders.created/v2.json \
    --mode BACKWARD 2>&1)"
  rc=$?
  set -e
  echo "$output"
  if [ "$rc" -eq 0 ]; then
    pass "check-compat orders.created v1 -> v2 exited 0 (PASS)"
  else
    fail "check-compat orders.created v1 -> v2 exited $rc (expected 0)"
  fi

  set +e
  output="$(run_cli check-compat \
    --base contracts/orders.created/v2.json \
    --candidate contracts/orders.created/v1.json \
    --mode BACKWARD 2>&1)"
  rc=$?
  set -e
  echo "$output"
  if [ "$rc" -eq 1 ]; then
    pass "check-compat orders.created v2 -> v1 exited 1 (FAIL, as expected)"
  else
    fail "check-compat orders.created v2 -> v1 exited $rc (expected 1)"
  fi
}

SERVICE_CONTAINER=""
SERVICE_VOLUME=""

cleanup_service() {
  if [ -n "$SERVICE_CONTAINER" ]; then
    docker rm -f "$SERVICE_CONTAINER" >/dev/null 2>&1 || true
  fi
  if [ -n "$SERVICE_VOLUME" ]; then
    docker volume rm -f "$SERVICE_VOLUME" >/dev/null 2>&1 || true
  fi
}
trap cleanup_service EXIT

print_service_logs() {
  echo "---- contract-service container logs ($SERVICE_CONTAINER) ----" >&2
  docker logs "$SERVICE_CONTAINER" >&2 2>&1 || true
  echo "---- end of contract-service container logs ----" >&2
}

smoke_service() {
  echo "== contract-service: $SERVICE_IMAGE ($(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$SERVICE_IMAGE"))"
  local suffix="$$-$RANDOM"
  SERVICE_CONTAINER="dcg-smoke-service-$suffix"
  SERVICE_VOLUME="dcg-smoke-sqlite-$suffix"
  docker volume create "$SERVICE_VOLUME" >/dev/null

  # Same environment, hardening and volumes as docker-compose.sqlite.yml. contracts/ is mounted
  # read-only (CONTRACTS_VOLUME_MODE=ro there). No host port is published: health is checked from
  # inside the container, so the smoke test never collides with a running stack.
  docker run -d \
    --name "$SERVICE_CONTAINER" \
    --init \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=256m \
    --security-opt no-new-privileges:true \
    --cap-drop ALL \
    -e SPRING_PROFILES_ACTIVE=sqlite-prod-lite \
    -e CONTRACTS_ROOT=/app/contracts \
    -e CONTRACTS_ARTIFACT_BACKEND=filesystem \
    -e CONTRACTS_ARTIFACT_S3_FALLBACK_ENABLED=false \
    -e CHECKS_DB_PATH=/var/lib/dcg/checks.db \
    -e CHECKS_DB_FAIL_FAST_STARTUP=true \
    -e APP_UI_ENABLED=true \
    -e APP_SECURITY_ENABLED=true \
    -e APP_SECURITY_USERNAME=dcg-sqlite-admin \
    -e APP_SECURITY_PASSWORD=change-me-local-demo \
    -e APP_SECURITY_ROLES=USER,WRITER \
    -e APP_SECURITY_WRITE_ROLE=WRITER \
    -e APP_SECURITY_EVIDENCE_AUTH_MODE=DISABLED \
    -e "JAVA_OPTS=-Dorg.sqlite.tmpdir=/var/lib/dcg -XX:InitialRAMPercentage=25 -XX:MaxRAMPercentage=75" \
    -v "$CONTRACTS_DIR:/app/contracts:ro" \
    -v "$SERVICE_VOLUME:/var/lib/dcg" \
    "$SERVICE_IMAGE" >/dev/null

  local deadline=$((SECONDS + SERVICE_TIMEOUT_SECONDS))
  local health="" status=""
  while [ "$SECONDS" -lt "$deadline" ]; do
    status="$(docker inspect --format '{{.State.Status}}' "$SERVICE_CONTAINER" 2>/dev/null || echo missing)"
    if [ "$status" != "running" ]; then
      break
    fi
    health="$(docker exec "$SERVICE_CONTAINER" curl -fsS http://127.0.0.1:8080/actuator/health 2>/dev/null || true)"
    if printf '%s' "$health" | grep -q '"status":"UP"'; then
      break
    fi
    sleep 2
  done

  if printf '%s' "$health" | grep -q '"status":"UP"'; then
    pass "contract-service /actuator/health is UP after $((SERVICE_TIMEOUT_SECONDS - (deadline - SECONDS)))s"
  else
    print_service_logs
    fail "contract-service did not report /actuator/health UP within ${SERVICE_TIMEOUT_SECONDS}s (container status: $status, last health: ${health:-none})"
    return
  fi

  local warn_count
  warn_count="$(docker logs "$SERVICE_CONTAINER" 2>&1 | grep -c 'WARN.*Evidence auth mode is DISABLED' || true)"
  if [ "$warn_count" -eq 1 ]; then
    pass "exactly one evidence-auth WARN line in the log"
  else
    print_service_logs
    fail "expected exactly one evidence-auth WARN line, found $warn_count"
  fi
}

if [ -n "$CLI_IMAGE" ]; then
  smoke_cli
fi
if [ -n "$SERVICE_IMAGE" ]; then
  smoke_service
fi

if [ "$FAILURES" -gt 0 ]; then
  echo "Smoke tests failed: $FAILURES check(s)." >&2
  exit 1
fi
echo "All smoke tests passed."
