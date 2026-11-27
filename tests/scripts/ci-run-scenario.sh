#!/usr/bin/env bash
# ==============================================================================
# ci-run-scenario.sh - GitLab CI wrapper for run-test.sh that captures
# structured JSON and JUnit XML results per matrix scenario.
# ==============================================================================
set -uo pipefail

SCENARIO="${1:-${SCENARIO:-}}"
MODE="${2:-full}" # plan or full
TIMEOUT="${TEST_TIMEOUT:-420}"

if [ -z "$SCENARIO" ]; then
  echo "Usage: $(basename "$0") <scenario> [plan|full]" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
REPORT_DIR="${PROJECT_ROOT}/reports"
mkdir -p "$REPORT_DIR"

LOG_FILE="${REPORT_DIR}/log-${SCENARIO}.txt"
JSON_FILE="${REPORT_DIR}/result-${SCENARIO}.json"
JUNIT_FILE="${REPORT_DIR}/junit-${SCENARIO}.xml"

START_TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
START_EPOCH=$(date +%s)

if [ "$MODE" = "plan" ]; then
  CMD=("${SCRIPT_DIR}/run-test.sh" -d "$SCENARIO" --plan)
else
  CMD=("${SCRIPT_DIR}/run-test.sh" -d "$SCENARIO" --full --auto-approve --timeout "$TIMEOUT")
fi

set +e
"${CMD[@]}" 2>&1 | tee "$LOG_FILE"
EXIT_CODE=${PIPESTATUS[0]}
set -e

END_TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
END_EPOCH=$(date +%s)
DURATION=$((END_EPOCH - START_EPOCH))

STATUS="passed"
if [ "$EXIT_CODE" -ne 0 ]; then
  STATUS="failed"
fi

# Extract summary metadata from tfvars if available
CFG_FILE="${PROJECT_ROOT}/tests/configs/${SCENARIO}.tfvars"
K8S_DISTRO=$(grep -E '^\s*k8s_distro\s*=' "$CFG_FILE" 2>/dev/null | head -n1 | sed -E 's/.*=\s*"([^"]+)".*/\1/' || echo "unknown")
SERVER_COUNT=$(grep -E '^\s*server_count\s*=' "$CFG_FILE" 2>/dev/null | head -n1 | sed -E 's/.*=\s*([0-9]+).*/\1/' || echo "unknown")
NAT_ENABLED=$(grep -E '^\s*enable_nat_gateway\s*=' "$CFG_FILE" 2>/dev/null | head -n1 | sed -E 's/.*=\s*(true|false).*/\1/' || echo "false")
AUTOSCALER=$(grep -E '^\s*worker_autoscaler_provider\s*=' "$CFG_FILE" 2>/dev/null | head -n1 | sed -E 's/.*=\s*"([^"]+)".*/\1/' || echo "none")

jq -n \
  --arg scenario "$SCENARIO" \
  --arg mode "$MODE" \
  --arg status "$STATUS" \
  --argjson exit_code "$EXIT_CODE" \
  --argjson duration_seconds "$DURATION" \
  --arg start_time "$START_TS" \
  --arg end_time "$END_TS" \
  --arg k8s_distro "$K8S_DISTRO" \
  --arg server_count "$SERVER_COUNT" \
  --arg nat_enabled "$NAT_ENABLED" \
  --arg autoscaler "$AUTOSCALER" \
  --arg job_url "${CI_JOB_URL:-local}" \
  '{
    scenario: $scenario,
    mode: $mode,
    status: $status,
    exit_code: $exit_code,
    duration_seconds: $duration_seconds,
    start_time: $start_time,
    end_time: $end_time,
    k8s_distro: $k8s_distro,
    server_count: $server_count,
    enable_nat_gateway: $nat_enabled,
    autoscaler: $autoscaler,
    job_url: $job_url
  }' > "$JSON_FILE"

# Emit JUnit XML for GitLab native Test Summary integration
FAILURE_BLOCK=""
FAILURES=0
if [ "$EXIT_CODE" -ne 0 ]; then
  FAILURES=1
  TAIL_LOG=$(tail -n 60 "$LOG_FILE" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g')
  FAILURE_BLOCK="      <failure message=\"Scenario ${SCENARIO} (${MODE}) exited with code ${EXIT_CODE}\">${TAIL_LOG}</failure>"
fi

cat > "$JUNIT_FILE" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<testsuites tests="1" failures="${FAILURES}" time="${DURATION}">
  <testsuite name="terraform-hcloud-k8s.${MODE}" tests="1" failures="${FAILURES}" time="${DURATION}">
    <testcase classname="scenario.${SCENARIO}" name="${SCENARIO} (${MODE})" time="${DURATION}">
${FAILURE_BLOCK}
    </testcase>
  </testsuite>
</testsuites>
EOF

exit "$EXIT_CODE"
