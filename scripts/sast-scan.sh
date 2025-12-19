#!/bin/bash
set -Euo pipefail

trap 'rc=$?; echo "ERROR rc=$rc at line $LINENO: $BASH_COMMAND" >&2' ERR

# Centralized configuration
BASE_PATH="/home/control/NCSFinalProject/Continuous-Secure-Development-Pipeline"
TARGET_DIR="${BASE_PATH}/semgrep/juice-shop"
REPORT_DIR="${BASE_PATH}/reports/semgrep"
REPO_URL="https://github.com/juice-shop/juice-shop.git"

# Ensure report directory exists
mkdir -p "$REPORT_DIR"

if [ ! -d "$TARGET_DIR/.git" ]; then
  git clone "$REPO_URL" "$TARGET_DIR"
else
  echo "Repo already cloned in $TARGET_DIR, skipping"
fi

# Run 1: JSON Output (Machine Readable)
docker run --rm --dns 8.8.8.8 \
  -v "${TARGET_DIR}":/src \
  -v "${REPORT_DIR}":/output \
  semgrep/semgrep:latest semgrep \
  --config=p/security-audit \
  --config=p/owasp-top-ten \
  --json --output=/output/semgrep-results.json /src

# Run 2: Text Output (Human Readable)
docker run --rm --dns 8.8.8.8 \
  -v "${TARGET_DIR}":/src \
  -v "${REPORT_DIR}":/output \
  semgrep/semgrep:latest semgrep \
  --config=p/security-audit \
  --config=p/owasp-top-ten \
  --text --output=/output/semgrep-report.txt /src
