#!/bin/bash
set -Euo pipefail

trap 'rc=$?; echo "ERROR rc=$rc at line $LINENO: $BASH_COMMAND" >&2' ERR

BASE_PATH="/home/control/NCSFinalProject/Continuous-Secure-Development-Pipeline"
JUICE_NAME="juice-shop"
JUICE_IMAGE="bkimminich/juice-shop:v19.0.0"
JUICE_URL="http://localhost:3000"

mkdir -p "${BASE_PATH}/reports/"{zap,nuclei,nikto,sqlmap}

container_exists() {
  docker container inspect "$JUICE_NAME" >/dev/null 2>&1
}

container_running() {
  [[ "$(docker container inspect -f '{{.State.Running}}' "$JUICE_NAME" 2>/dev/null || echo false)" == "true" ]]
}

wait_until_ready() {
  echo "Waiting for Juice Shop to be ready..."
  timeout 60s bash -c "until curl -fsS ${JUICE_URL} >/dev/null; do sleep 2; done" \
    || (echo "Juice Shop failed to become ready" >&2; return 1)
  echo "Juice Shop is UP."
}

start_juice_shop() {
  # Remove stale container if it exists (exited/created/etc.)
  if container_exists && ! container_running; then
    echo "Found stopped/crashed Juice Shop container. Removing it..."
    docker rm -f "$JUICE_NAME" >/dev/null 2>&1 || true
  fi

  if container_running; then
    echo "Juice Shop already running."
    return 0
  fi

  echo "Starting Juice Shop container..."
  docker run -d --name "$JUICE_NAME" -p 3000:3000 "$JUICE_IMAGE" >/dev/null
  wait_until_ready
}

ensure_juice_shop() {
  if ! container_running; then
    echo "Juice Shop is not running (crashed or missing). Restarting..."
    start_juice_shop
  fi
}

cleanup() {
  echo "Cleanup: stopping/removing Juice Shop container if present..."
  if container_running; then
    docker stop "$JUICE_NAME" >/dev/null 2>&1 || true
  fi
  # Remove either way (running or already crashed/stopped)
  docker rm -f "$JUICE_NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Initial start
start_juice_shop
echo "Starting scans..."

# 1) ZAP
ensure_juice_shop
docker run --rm --network host \
  -v "${BASE_PATH}/reports/zap":/zap/wrk/:rw \
  zaproxy/zap-stable:latest zap-baseline.py \
  -t "${JUICE_URL}" -r report-noauth.html -J zap-report-noauth.json

# 2) Nuclei
ensure_juice_shop
docker run --rm --network host \
  -v "${BASE_PATH}/reports/nuclei":/app \
  projectdiscovery/nuclei:latest \
  -u "${JUICE_URL}" -jsonl -o /app/nuclei-results.json

# 3) Nikto
ensure_juice_shop
docker run --rm --network host \
  -v "${BASE_PATH}/reports/nikto":/tmp \
  ghcr.io/sullo/nikto:latest \
  -h "${JUICE_URL}" -o /tmp/nikto-results.txt

# 4) SQLMap (Search)
ensure_juice_shop
docker run --rm --network host \
  -v "${BASE_PATH}/reports/sqlmap":/output \
  sqlmapproject/sqlmap \
  -u "${JUICE_URL}/rest/products/search?q=*" \
  --dbms=sqlite --batch --level=3 --risk=2 --technique=B --threads=5 --output-dir=/output

# 5) SQLMap (Login)
ensure_juice_shop
docker run --rm --network host \
  -v "${BASE_PATH}/reports/sqlmap":/output \
  sqlmapproject/sqlmap \
  -u "${JUICE_URL}/rest/user/login" \
  --data '{"email":"*","password":"test"}' \
  --method POST \
  --headers='Content-Type: application/json' \
  --dbms=sqlite --batch --level=5 --risk=3 --technique=BT --threads=5 --risk=3 --output-dir=/output --dump

