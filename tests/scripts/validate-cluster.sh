#!/usr/bin/env bash
# ==============================================================================
# validate-cluster.sh - Generic Kubernetes Cluster Health & Workload Validator
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

KUBECONFIG_FILE=""
EXPECTED_NODES=1
DISTRO_NAME="kubernetes"
READY_TIMEOUT=300
RUN_WORKLOAD_TEST=true

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  -k, --kubeconfig PATH     Path to kubeconfig file (Required)
  -n, --expected-nodes NUM   Expected number of nodes (Default: 1)
  -d, --distro NAME         Distribution name (e.g. k3s, rke2, talos)
  -t, --timeout SECONDS     Timeout in seconds for nodes to become Ready (Default: 300)
      --skip-workload       Skip creating and verifying smoke test workload
  -h, --help                Show this help message
EOF
  exit 1
}

# Parse Command-Line Arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    -k|--kubeconfig)
      KUBECONFIG_FILE="$2"
      shift 2
      ;;
    -n|--expected-nodes)
      EXPECTED_NODES="$2"
      shift 2
      ;;
    -d|--distro)
      DISTRO_NAME="$2"
      shift 2
      ;;
    -t|--timeout)
      READY_TIMEOUT="$2"
      shift 2
      ;;
    --skip-workload)
      RUN_WORKLOAD_TEST=false
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      log_error "Unknown argument: $1"
      usage
      ;;
  esac
done

if [ -z "$KUBECONFIG_FILE" ] || [ ! -f "$KUBECONFIG_FILE" ]; then
  log_error "Kubeconfig file is required and must exist. Passed: '${KUBECONFIG_FILE}'"
  exit 1
fi

export KUBECONFIG="$KUBECONFIG_FILE"

# Validation Tracker
PASSED_CHECKS=0
FAILED_CHECKS=0
START_TIME=$(date +%s)

record_pass() {
  log_success "$1"
  PASSED_CHECKS=$((PASSED_CHECKS + 1))
}

record_fail() {
  log_error "$1"
  FAILED_CHECKS=$((FAILED_CHECKS + 1))
}

log_step "1. Validating Kubernetes Cluster API Endpoint"
if kubectl cluster-info >/dev/null 2>&1; then
  record_pass "Kubernetes API server endpoint is responsive"
  kubectl cluster-info | head -n 2
else
  record_fail "Unable to reach Kubernetes API via '${KUBECONFIG_FILE}'"
  exit 1
fi

log_step "2. Validating Control Plane Node Count & Ready Status"
log_info "Expecting at least ${EXPECTED_NODES} node(s)..."

NODE_WAIT_START=$(date +%s)
ALL_NODES_READY=false

while true; do
  CURRENT_TIME=$(date +%s)
  ELAPSED=$((CURRENT_TIME - NODE_WAIT_START))

  TOTAL_NODES=$(kubectl get nodes --no-headers 2>/dev/null | wc -l || true)
  READY_NODES=$(kubectl get nodes --no-headers 2>/dev/null | grep -ci " Ready" || true)
  TOTAL_NODES="${TOTAL_NODES:-0}"
  READY_NODES="${READY_NODES:-0}"

  if [ "$TOTAL_NODES" -ge "$EXPECTED_NODES" ] && [ "$READY_NODES" -ge "$EXPECTED_NODES" ]; then
    ALL_NODES_READY=true
    break
  fi

  if [ "$ELAPSED" -ge "$READY_TIMEOUT" ]; then
    log_error "Timeout (${READY_TIMEOUT}s) reached waiting for nodes. Current: ${READY_NODES}/${TOTAL_NODES} Ready (Expected: ${EXPECTED_NODES})"
    break
  fi

  log_info "Nodes: ${READY_NODES}/${EXPECTED_NODES} Ready (${ELAPSED}s elapsed). Waiting..."
  sleep 5
done

kubectl get nodes -o wide

if [ "$ALL_NODES_READY" = true ]; then
  record_pass "All ${EXPECTED_NODES} node(s) reached 'Ready' status"
else
  record_fail "Node readiness check failed within ${READY_TIMEOUT} seconds"
fi

log_step "3. Validating Core System Pods in 'kube-system'"
SYSTEM_PODS_TOTAL=$(kubectl get pods -n kube-system --no-headers 2>/dev/null | wc -l || echo "0")

if [ "$SYSTEM_PODS_TOTAL" -gt 0 ]; then
  log_info "Waiting up to 120s for core system pods to be Running/Completed..."
  kubectl wait --for=condition=Ready pods --all -n kube-system --timeout=120s 2>/dev/null || true
  
  NON_READY_PODS=$(kubectl get pods -n kube-system --no-headers 2>/dev/null | grep -cv -E "Running|Completed" || true)
  NON_READY_PODS="${NON_READY_PODS:-0}"
  kubectl get pods -n kube-system -o wide
  
  if [ "$NON_READY_PODS" -eq 0 ]; then
    record_pass "All system pods in 'kube-system' are Running or Completed"
  else
    log_warn "${NON_READY_PODS} system pods not in Running/Completed state yet."
  fi
else
  log_warn "No pods found in kube-system yet."
fi

# Step 4: Smoke Test Workload (Pod scheduling & in-cluster DNS)
if [ "$RUN_WORKLOAD_TEST" = true ]; then
  log_step "4. Deploying Smoke Test Workload (Scheduling & CoreDNS Verification)"
  TEST_NS="k8s-validate-$(date +%s)"
  TEST_POD="smoke-test"

  log_info "Creating temporary test namespace '${TEST_NS}'..."
  kubectl create namespace "${TEST_NS}"

  cleanup_smoke_test() {
    log_info "Cleaning up temporary namespace '${TEST_NS}'..."
    kubectl delete namespace "${TEST_NS}" --ignore-not-found=true --timeout=60s >/dev/null 2>&1 || true
  }
  trap cleanup_smoke_test EXIT

  log_info "Launching lightweight test pod '${TEST_POD}'..."
  kubectl run "${TEST_POD}" \
    --namespace="${TEST_NS}" \
    --image=alpine:latest \
    --restart=Never \
    --command -- sleep 3600

  log_info "Waiting for pod '${TEST_POD}' to be Ready..."
  if kubectl wait --namespace="${TEST_NS}" --for=condition=Ready "pod/${TEST_POD}" --timeout=90s >/dev/null 2>&1; then
    record_pass "Smoke test pod scheduled and running successfully"

    log_info "Testing in-cluster CoreDNS resolution..."
    if kubectl exec -n "${TEST_NS}" "${TEST_POD}" -- nslookup kubernetes.default.svc.cluster.local >/dev/null 2>&1; then
      record_pass "In-cluster CoreDNS resolution verified (kubernetes.default.svc.cluster.local)"
    else
      record_fail "CoreDNS resolution failed inside smoke test pod"
    fi
  else
    record_fail "Smoke test pod failed to schedule or enter Ready state within 90s"
  fi

  # Explicit cleanup
  kubectl delete namespace "${TEST_NS}" --ignore-not-found=true --timeout=60s >/dev/null 2>&1 || true
  trap - EXIT
fi

TOTAL_TIME=$(( $(date +%s) - START_TIME ))

echo ""
echo -e "${BOLD}========================================================================${NC}"
echo -e "${BOLD}  CLUSTER VALIDATION SCORECARD: ${DISTRO_NAME^^}${NC}"
echo -e "${BOLD}========================================================================${NC}"
echo -e "  Passed Checks: ${GREEN}${PASSED_CHECKS}${NC}"
echo -e "  Failed Checks: $([ $FAILED_CHECKS -eq 0 ] && echo -e "${GREEN}0${NC}" || echo -e "${RED}${FAILED_CHECKS}${NC}")"
echo -e "  Total Time:    ${TOTAL_TIME}s"
echo -e "${BOLD}========================================================================${NC}"

if [ "$FAILED_CHECKS" -gt 0 ]; then
  log_error "Validation failed with ${FAILED_CHECKS} error(s)."
  exit 1
fi

log_success "All cluster validation checks passed successfully for ${DISTRO_NAME^^}!"
exit 0
