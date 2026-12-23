#!/usr/bin/env bash
set -euo pipefail

TARGET_TAG="${1:-${IMAGE_TAG:-}}"
REGISTRY_NAMESPACE="${2:-${REGISTRY_NAMESPACE:-ghcr.io/ramsharancse-alt}}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
STATE_FILE="${STATE_FILE:-.last_good_tag}"
APP_URL="${APP_URL:-http://127.0.0.1:8080}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-90}"

if [[ -z "${TARGET_TAG}" ]]; then
  echo "Usage: $0 <IMAGE_TAG> [REGISTRY_NAMESPACE]" >&2
  exit 1
fi

if [[ ! -f "${COMPOSE_FILE}" ]]; then
  echo "ERROR: ${COMPOSE_FILE} not found in $(pwd)" >&2
  exit 1
fi

if [[ ! -f ".env" ]]; then
  echo "ERROR: .env file not found in $(pwd). Create it from .env.example on the VM." >&2
  exit 1
fi

export REGISTRY_NAMESPACE

detect_previous_tag() {
  if [[ -f "${STATE_FILE}" ]]; then
    local saved
    saved="$(tr -d '[:space:]' < "${STATE_FILE}")"
    if [[ -n "${saved}" ]]; then
      echo "${saved}"
      return 0
    fi
  fi

  local api_cid
  api_cid="$(IMAGE_TAG="${TARGET_TAG}" docker compose -f "${COMPOSE_FILE}" ps -q api 2>/dev/null || true)"
  if [[ -n "${api_cid}" ]]; then
    local img
    img="$(docker inspect --format '{{.Config.Image}}' "${api_cid}" 2>/dev/null || true)"
    if [[ "${img}" == *:* ]]; then
      echo "${img##*:}"
      return 0
    fi
  fi

  echo ""
}

wait_for_healthy() {
  local tag="$1"
  local deadline=$((SECONDS + HEALTH_TIMEOUT))
  local services=(postgres redis api worker frontend)

  echo "Waiting up to ${HEALTH_TIMEOUT}s for services to become healthy (tag: ${tag})..."
  while (( SECONDS < deadline )); do
    local all_healthy=true
    for svc in "${services[@]}"; do
      local cid status
      cid="$(IMAGE_TAG="${tag}" docker compose -f "${COMPOSE_FILE}" ps -q "${svc}" 2>/dev/null || true)"
      if [[ -z "${cid}" ]]; then
        all_healthy=false
        break
      fi
      status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "${cid}" 2>/dev/null || echo "missing")"
      if [[ "${status}" != "healthy" ]]; then
        all_healthy=false
        break
      fi
    done

    if [[ "${all_healthy}" == true ]]; then
      echo "All services are healthy."
      return 0
    fi
    sleep 3
  done

  echo "ERROR: Timed out waiting for services to report healthy." >&2
  IMAGE_TAG="${tag}" docker compose -f "${COMPOSE_FILE}" ps >&2 || true
  return 1
}

run_smoke_tests() {
  local expected_sha="$1"
  local health_body orders_body version_body

  echo "Running smoke tests against ${APP_URL} (expecting commit ${expected_sha})..."

  health_body="$(curl --silent --show-error --fail --max-time 10 "${APP_URL}/api/health")"
  if ! grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"' <<< "${health_body}"; then
    echo "ERROR: /api/health unexpected payload: ${health_body}" >&2
    return 1
  fi
  echo "  [PASS] GET /api/health -> ${health_body}"

  orders_body="$(curl --silent --show-error --fail --max-time 10 "${APP_URL}/api/orders")"
  if ! grep -Eq '^[[:space:]]*\[' <<< "${orders_body}"; then
    echo "ERROR: /api/orders did not return a JSON array: ${orders_body}" >&2
    return 1
  fi
  echo "  [PASS] GET /api/orders -> valid JSON array"

  version_body="$(curl --silent --show-error --fail --max-time 10 "${APP_URL}/api/version")"
  if ! grep -Eq "\"commit\"[[:space:]]*:[[:space:]]*\"${expected_sha}\"" <<< "${version_body}"; then
    echo "ERROR: /api/version commit mismatch (expected ${expected_sha}): ${version_body}" >&2
    return 1
  fi
  echo "  [PASS] GET /api/version -> ${version_body}"
}

deploy_release() {
  local tag="$1"
  echo "Pulling images for tag ${tag} from ${REGISTRY_NAMESPACE}..."
  IMAGE_TAG="${tag}" docker compose -f "${COMPOSE_FILE}" pull
  echo "Starting stack for tag ${tag}..."
  IMAGE_TAG="${tag}" docker compose -f "${COMPOSE_FILE}" up -d --remove-orphans
  wait_for_healthy "${tag}"
  run_smoke_tests "${tag}"
}

PREV_TAG="$(detect_previous_tag)"
echo "Target tag: ${TARGET_TAG} | Previous healthy tag: ${PREV_TAG:-none}"

if deploy_release "${TARGET_TAG}"; then
  printf '%s\n' "${TARGET_TAG}" > "${STATE_FILE}"
  echo "Deployment succeeded. Recorded ${TARGET_TAG} in ${STATE_FILE}."
  exit 0
fi

echo "ERROR: Deployment or smoke tests failed for tag ${TARGET_TAG}." >&2
IMAGE_TAG="${TARGET_TAG}" docker compose -f "${COMPOSE_FILE}" logs --tail=30 migrate api worker frontend >&2 || true

if [[ -n "${PREV_TAG}" && "${PREV_TAG}" != "${TARGET_TAG}" ]]; then
  echo "Initiating automatic rollback to last known healthy tag: ${PREV_TAG}" >&2
  if deploy_release "${PREV_TAG}"; then
    echo "Rollback to ${PREV_TAG} succeeded and passed smoke tests." >&2
  else
    echo "CRITICAL: Rollback to ${PREV_TAG} also failed! Manual intervention required." >&2
  fi
else
  echo "No distinct previous healthy tag available in ${STATE_FILE}; skipping automatic rollback." >&2
fi

exit 1
