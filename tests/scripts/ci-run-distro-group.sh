#!/usr/bin/env bash
# ==============================================================================
# ci-run-distro-group.sh - Runs a list of scenarios sequentially for a distro
# group, ensuring teardown between scenarios and collecting all reports.
# ==============================================================================
set -uo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $(basename "$0") <scenario1> [scenario2 ...]" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
GROUP_FAILED=0

for SCENARIO in "$@"; do
  echo "========================================================================"
  echo "  DISTRO GROUP: Running scenario '${SCENARIO}' sequentially"
  echo "========================================================================"
  if ! "${SCRIPT_DIR}/ci-run-scenario.sh" "$SCENARIO" full; then
    GROUP_FAILED=1
    # Safety teardown before moving to the next scenario in the same workspace
    if [ -f "${PROJECT_ROOT}/terraform.tfstate" ] && [ -f "${PROJECT_ROOT}/tests/configs/${SCENARIO}.tfvars" ]; then
      (cd "$PROJECT_ROOT" && terraform destroy -var-file="tests/configs/${SCENARIO}.tfvars" -auto-approve) || true
    fi
  fi
done

exit "$GROUP_FAILED"
