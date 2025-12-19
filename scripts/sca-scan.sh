#!/bin/bash
set -Euo pipefail

trap 'rc=$?; echo "ERROR rc=$rc at line $LINENO: $BASH_COMMAND" >&2' ERR

BASE_PATH="/home/control/NCSFinalProject/Continuous-Secure-Development-Pipeline"
REPORT_DIR="${BASE_PATH}/reports/trivy"

mkdir -p "$REPORT_DIR"

# Step 1: Run the actual scan once and save as JSON
docker run --rm \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "${BASE_PATH}":/tmp \
  aquasec/trivy:latest image \
  --format json \
  --output /tmp/reports/trivy/juice-shop-trivy-detailed.json \
  --list-all-pkgs \
  bkimminich/juice-shop:v19.0.0

# Step 2: Convert the JSON report to Table format (Instant)
# Note: Input file path is relative to the container mount
docker run --rm \
  -v "${BASE_PATH}":/tmp \
  aquasec/trivy:latest convert \
  --format table \
  --output /tmp/reports/trivy/juice-shop-trivy-table.txt \
  /tmp/reports/trivy/juice-shop-trivy-detailed.json

