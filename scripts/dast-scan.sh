#!/usr/bin/env bash
set -Euo pipefail

BASE_PATH="/home/control/NCSFinalProject/Continuous-Secure-Development-Pipeline"
JUICE_NAME="juice-shop"
JUICE_IMAGE="bkimminich/juice-shop:v19.0.0"
JUICE_URL="http://localhost:3000"

mkdir -p "${BASE_PATH}/reports/"{zap,nuclei,nikto,sqlmap}

log()  { echo "[dast] $*"; }
warn() { echo "[dast][WARN] $*" >&2; }
err()  { echo "[dast][ERROR] $*" >&2; }


fatal() {
  local rc=$?
  err "FATAL rc=$rc at line $LINENO: $BASH_COMMAND"
  exit "$rc"
}
trap fatal ERR

container_exists() {
  docker container inspect "$JUICE_NAME" >/dev/null 2>&1
}

container_running() {
  [[ "$(docker container inspect -f '{{.State.Running}}' "$JUICE_NAME" 2>/dev/null || echo false)" == "true" ]]
}

wait_until_ready() {
  log "Waiting for Juice Shop to be ready..."

  local deadline=$((SECONDS + 60))

  while (( SECONDS < deadline )); do
    # Expected during warm-up: connection reset/empty reply/etc.
    if curl -fsS --max-time 2 "${JUICE_URL}" >/dev/null 2>&1; then
      log "Juice Shop is UP."
      return 0
    fi
    sleep 2
  done

  err "Juice Shop failed to become ready (timeout)."
  return 1
}

start_juice_shop() {
  # Remove stale container if it exists but isn't running (crashed/exited/etc.).
  if container_exists && ! container_running; then
    warn "Found stopped/crashed Juice Shop container. Removing it..."
    docker rm -f "$JUICE_NAME" >/dev/null 2>&1 || true
  fi

  if container_running; then
    log "Juice Shop already running."
    return 0
  fi

  log "Starting Juice Shop container..."
  docker run -d --name "$JUICE_NAME" -p 3000:3000 "$JUICE_IMAGE" >/dev/null

  # Hard requirement: if it never becomes ready, fail the whole script.
  wait_until_ready
}

ensure_juice_shop() {
  if ! container_running; then
    warn "Juice Shop is not running (crashed or missing). Restarting..."
    start_juice_shop
  fi
}

cleanup() {
  log "Cleanup: stopping/removing Juice Shop container if present..."

  if container_running; then
    docker stop "$JUICE_NAME" >/dev/null 2>&1 || true
  fi

  docker rm -f "$JUICE_NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

run_scanner() {
  local name="$1"
  shift

  if [[ $# -eq 0 ]]; then
    warn "Scanner '${name}' has no command configured. Skipping."
    return 0
  fi

  ensure_juice_shop

  log "=== Running: ${name} ==="

  # Disable ERR trap for the scanner run, and don't use 'set -e' for it.
  local rc=0
  local old_trap
  old_trap="$(trap -p ERR)"         # capture current ERR trap
  trap - ERR                        # disable ERR trap

  set +e
  "$@"
  rc=$?
  set -e

  eval "$old_trap" >/dev/null 2>&1 || true  # restore ERR trap (best-effort)

  if [[ $rc -ne 0 ]]; then
    warn "Scanner '${name}' failed (rc=$rc). Continuing."
  else
    log "Scanner '${name}' finished successfully."
  fi

  return 0
}

# ---- Main ----
start_juice_shop
log "Starting scans..."

run_scanner "ZAP baseline" \
  docker run --rm --network host \
    -v "${BASE_PATH}/reports/zap":/zap/wrk/:rw \
    zaproxy/zap-stable:latest zap-baseline.py \
      -t "${JUICE_URL}" -r report-noauth.html -J zap-report-noauth.json

run_scanner "Nuclei" \
  docker run --rm --network host \
    -v "${BASE_PATH}/reports/nuclei":/app \
    projectdiscovery/nuclei:latest \
      -u "${JUICE_URL}" -jsonl -o /app/nuclei-results.json

run_scanner "Nikto" \
  docker run --rm --network host \
    -v "${BASE_PATH}/reports/nikto":/tmp \
    ghcr.io/sullo/nikto:latest \
      -h "${JUICE_URL}" -o /tmp/nikto-results.txt

run_scanner "SQLMap (search)" \
  docker run --rm --network host \
    -v "${BASE_PATH}/reports/sqlmap":/output \
    sqlmapproject/sqlmap \
      -u "${JUICE_URL}/rest/products/search?q=*" \
      --dbms=sqlite --batch --level=3 --risk=2 --technique=B --threads=5 --output-dir=/output

run_scanner "SQLMap (login)" \
  docker run --rm --network host \
    -v "${BASE_PATH}/reports/sqlmap":/output \
    sqlmapproject/sqlmap \
      -u "${JUICE_URL}/rest/user/login" \
      --data '{"email":"*","password":"test"}' \
      --method POST \
      --headers='Content-Type: application/json' \
      --dbms=sqlite --batch --level=5 --risk=3 --technique=BT --threads=5 --output-dir=/output --dump

log "All scans attempted."

