#!/bin/bash
set -Euo pipefail

trap 'rc=$?; echo "ERROR rc=$rc at line $LINENO: $BASH_COMMAND" >&2' ERR

BASE_PATH="/home/control/NCSFinalProject/Continuous-Secure-Development-Pipeline"

# Ensure output directories exist to avoid permission issues
mkdir -p "${BASE_PATH}/reports/"{zap,nuclei,nikto,sqlmap}

echo "Starting Juice Shop container..."
# Run container in background
CID=$(docker run -d --rm --name juice-shop -p 3000:3000 bkimminich/juice-shop:v19.0.0)

# Ensure container is cleaned up even if scripts fail
cleanup() {
  echo "Stopping Juice Shop container..."
  docker kill "$CID" || true 
  # No need for rm because --rm was used in run
}
trap cleanup EXIT

# Wait for the application to actually accept connections
echo "Waiting for Juice Shop to be ready..."
timeout 60s bash -c 'until curl -s http://localhost:3000 > /dev/null; do sleep 2; done' || (echo "Juice Shop failed to start" && exit 1)
echo "Juice Shop is UP. Starting scans..."

# 1. ZAP Scan (Fixed volume mount: semgrep -> zap)
docker run --rm --network host \
  -v "${BASE_PATH}/reports/zap":/zap/wrk/:rw \
  zaproxy/zap-stable:latest zap-baseline.py \
  -t http://localhost:3000 -r report-noauth.html -J zap-report-noauth.json

# 2. Nuclei Scan
docker run --rm --network host \
  -v "${BASE_PATH}/reports/nuclei":/app \
  projectdiscovery/nuclei:latest \
  -u http://localhost:3000 -jsonl -o /app/nuclei-results.json

# 3. Nikto Scan
docker run --rm --network host \
  -v "${BASE_PATH}/reports/nikto":/tmp \
  sullo/nikto:latest \
  -h http://localhost:3000 -o /tmp/nikto-results.txt

# 4. SQLMap (Search)
docker run --rm --network container:juice-shop \
  -v "${BASE_PATH}/reports/sqlmap":/output \
  sqlmapproject/sqlmap \
  -u "http://localhost:3000/rest/products/search?q=*" \
  --dbms=sqlite --batch --level=3 --risk=2 --technique=B --threads=5 --output-dir=/output

# 5. SQLMap (Login)
docker run --rm --network container:juice-shop \
  -v "${BASE_PATH}/reports/sqlmap":/output \
  sqlmapproject/sqlmap \
  -u "http://localhost:3000/rest/user/login" \
  --data '{"email":"*","password":"test"}' \
  --method POST \
  --headers='Content-Type: application/json' \
  --dbms=sqlite --batch --level=5 --risk=3 --technique=BT --threads=5 --output-dir=/output --dump
