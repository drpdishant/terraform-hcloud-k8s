#!/usr/bin/env bash
# ==============================================================================
# ci-generate-report.sh - Aggregates reports/result-*.json into comprehensive
# Markdown and HTML test reports.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
REPORT_DIR="${PROJECT_ROOT}/reports"
MD_REPORT="${REPORT_DIR}/test-report.md"
HTML_REPORT="${REPORT_DIR}/test-report.html"

mkdir -p "$REPORT_DIR"

shopt -s nullglob
RESULT_FILES=("${REPORT_DIR}"/result-*.json)
shopt -u nullglob

if [ ${#RESULT_FILES[@]} -eq 0 ]; then
  echo "No result-*.json files found in ${REPORT_DIR}." >&2
  exit 1
fi

TOTAL=${#RESULT_FILES[@]}
PASSED=$(jq -s '[.[] | select(.status=="passed")] | length' "${RESULT_FILES[@]}")
FAILED=$(jq -s '[.[] | select(.status!="passed")] | length' "${RESULT_FILES[@]}")
TOTAL_DURATION=$(jq -s '[.[].duration_seconds] | add // 0' "${RESULT_FILES[@]}")
GENERATED_AT=$(date -u +"%Y-%m-%d %H:%M:%S UTC")

cat > "$MD_REPORT" <<EOF
# Terraform Hetzner Kubernetes — Full Test Matrix Report

- **Generated At**: ${GENERATED_AT}
- **Pipeline**: ${CI_PIPELINE_URL:-local}
- **Commit**: \`${CI_COMMIT_SHORT_SHA:-$(git -C "$PROJECT_ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")}\` (${CI_COMMIT_REF_NAME:-local})
- **Total Scenarios**: ${TOTAL} | **Passed**: ${PASSED} | **Failed**: ${FAILED} | **Total Duration**: ${TOTAL_DURATION}s
- **Excluded**: Hetzner Robot (\`modules/robot-worker/\`) — excluded per test policy

---

## Scenario Results

| Scenario | Mode | Distro | Control Planes | NAT Gateway | Autoscaler | Status | Duration | Job |
| :--- | :--- | :--- | :---: | :---: | :--- | :---: | :---: | :--- |
EOF

jq -s -r '
  sort_by(.scenario)[] |
  "| `\(.scenario)` | `\(.mode)` | `\(.k8s_distro)` | \(.server_count) | \(.enable_nat_gateway) | `\(.autoscaler)` | " +
  (if .status == "passed" then "✅ PASSED" else "❌ FAILED (\(.exit_code))" end) +
  " | \(.duration_seconds)s | [log](\(.job_url)) |"
' "${RESULT_FILES[@]}" >> "$MD_REPORT"

cat >> "$MD_REPORT" <<EOF

---

## Failure Details (If Any)
EOF

if [ "$FAILED" -eq 0 ]; then
  echo "" >> "$MD_REPORT"
  echo "All ${TOTAL} scenarios passed with 0 failures." >> "$MD_REPORT"
else
  for f in "${RESULT_FILES[@]}"; do
    st=$(jq -r '.status' "$f")
    if [ "$st" != "passed" ]; then
      sc=$(jq -r '.scenario' "$f")
      echo "" >> "$MD_REPORT"
      echo "### Scenario: \`${sc}\`" >> "$MD_REPORT"
      echo '```text' >> "$MD_REPORT"
      tail -n 60 "${REPORT_DIR}/log-${sc}.txt" 2>/dev/null >> "$MD_REPORT" || echo "(no log found)" >> "$MD_REPORT"
      echo '```' >> "$MD_REPORT"
    fi
  done
fi

# Generate standalone HTML report
cat > "$HTML_REPORT" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <title>Terraform HCloud K8s — Test Matrix Report</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; margin: 2rem; background: #0f172a; color: #e2e8f0; }
    h1, h2 { color: #f8fafc; }
    .cards { display: flex; gap: 1rem; margin: 1.5rem 0; flex-wrap: wrap; }
    .card { background: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 1rem 1.5rem; min-width: 140px; }
    .card .label { font-size: 0.8rem; color: #94a3b8; text-transform: uppercase; }
    .card .val { font-size: 1.6rem; font-weight: 700; margin-top: 0.25rem; }
    .pass { color: #4ade80; }
    .fail { color: #f87171; }
    table { width: 100%; border-collapse: collapse; margin-top: 1rem; background: #1e293b; border-radius: 8px; overflow: hidden; }
    th, td { padding: 0.75rem 1rem; text-align: left; border-bottom: 1px solid #334155; }
    th { background: #0b1220; color: #94a3b8; font-size: 0.85rem; text-transform: uppercase; }
    a { color: #38bdf8; text-decoration: none; }
    code { background: #0b1220; padding: 0.15rem 0.35rem; border-radius: 4px; }
  </style>
</head>
<body>
  <h1>Terraform HCloud K8s — Test Matrix Report</h1>
  <p>Generated: ${GENERATED_AT} | Commit: <code>${CI_COMMIT_SHORT_SHA:-local}</code> | Excluded: Hetzner Robot</p>
  <div class="cards">
    <div class="card"><div class="label">Total</div><div class="val">${TOTAL}</div></div>
    <div class="card"><div class="label">Passed</div><div class="val pass">${PASSED}</div></div>
    <div class="card"><div class="label">Failed</div><div class="val fail">${FAILED}</div></div>
    <div class="card"><div class="label">Total Duration</div><div class="val">${TOTAL_DURATION}s</div></div>
  </div>
  <table>
    <thead>
      <tr>
        <th>Scenario</th><th>Mode</th><th>Distro</th><th>Control Planes</th><th>NAT</th><th>Autoscaler</th><th>Status</th><th>Duration</th><th>Job</th>
      </tr>
    </thead>
    <tbody>
EOF

jq -s -r '
  sort_by(.scenario)[] |
  "      <tr><td><code>\(.scenario)</code></td><td><code>\(.mode)</code></td><td><code>\(.k8s_distro)</code></td><td>\(.server_count)</td><td>\(.enable_nat_gateway)</td><td><code>\(.autoscaler)</code></td><td class=\"" +
  (if .status == "passed" then "pass\">PASSED" else "fail\">FAILED (\(.exit_code))" end) +
  "</td><td>\(.duration_seconds)s</td><td><a href=\"\(.job_url)\">Job</a></td></tr>"
' "${RESULT_FILES[@]}" >> "$HTML_REPORT"

cat >> "$HTML_REPORT" <<EOF
    </tbody>
  </table>
</body>
</html>
EOF

cat "$MD_REPORT"

if [ "$FAILED" -gt 0 ]; then
  exit 1
fi
