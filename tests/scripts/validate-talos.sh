#!/usr/bin/env bash
# ==============================================================================
# validate-talos.sh - Talos Linux & Sidero Omni Cluster Health Validator
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

check_prerequisites "talos"
setup_tmp_dir

log_step "Fetching Talos Linux Terraform Infrastructure Details"
LB_IP=$(get_tf_output "k8s_load_balancer_ip")
CP_SERVERS_JSON=$(get_tf_output_json "control_plane_servers")
SERVER_COUNT=$(echo "$CP_SERVERS_JSON" | jq 'length')
WORKER_COUNT=$(get_tf_output_json "worker_servers" | jq 'length // 0')
EXPECTED_NODES=$((SERVER_COUNT + WORKER_COUNT))

if [ -z "$LB_IP" ] || [ "$SERVER_COUNT" -eq 0 ]; then
  log_error "Failed to retrieve Load Balancer IP or control plane servers from Terraform output."
  log_error "Ensure 'terraform apply' has completed successfully."
  exit 1
fi

log_info "Hetzner Load Balancer IP: ${LB_IP}"
log_info "Total Control Plane Nodes: ${SERVER_COUNT}"
log_info "Total Worker Nodes: ${WORKER_COUNT}"

log_step "Step 1: Checking Talos API Port 50000 & Kubernetes API Port 6443"
wait_for_port "$LB_IP" 50000 "Talos Linux API (Port 50000)" 360
wait_for_port "$LB_IP" 6443 "Kubernetes API Server (Port 6443)" 360

log_step "Step 2: Checking Talosctl Configuration and Node API Connectivity"
TALOS_KUBECONFIG="${TMP_DIR}/kubeconfig-talos.yaml"
TALOS_CONFIG="${TMP_DIR}/talosconfig-talos.yaml"
rm -f "${TALOS_KUBECONFIG}" "${TALOS_CONFIG}"

TF_TALOSCONFIG=$(get_tf_output "talosconfig" || true)
TF_KUBECONFIG=$(get_tf_output "kubeconfig" || true)

if [ -n "$TF_TALOSCONFIG" ] && [ "$TF_TALOSCONFIG" != "null" ]; then
  printf '%s\n' "$TF_TALOSCONFIG" > "${TALOS_CONFIG}"
  chmod 600 "${TALOS_CONFIG}"
  log_success "Talosconfig retrieved from Terraform output: ${TALOS_CONFIG}"
fi

if [ -n "$TF_KUBECONFIG" ] && [ "$TF_KUBECONFIG" != "null" ]; then
  printf '%s\n' "$TF_KUBECONFIG" > "${TALOS_KUBECONFIG}"
  chmod 600 "${TALOS_KUBECONFIG}"
  log_success "Kubeconfig retrieved from Terraform output: ${TALOS_KUBECONFIG}"
fi

if command -v talosctl >/dev/null 2>&1; then
  FIRST_CP_IP=$(echo "$CP_SERVERS_JSON" | jq -r '.[0].public_ip // empty')
  if [ -f "${TALOS_CONFIG}" ] && [ -n "${FIRST_CP_IP}" ]; then
    log_info "Querying Talos version via ${FIRST_CP_IP}..."
    talosctl --talosconfig "${TALOS_CONFIG}" --nodes "${FIRST_CP_IP}" --endpoints "${FIRST_CP_IP}" version --short || log_warn "Talos API still synchronizing."
  else
    log_info "Querying Talos version via Load Balancer endpoint..."
    talosctl --endpoints "${LB_IP}" version --short 2>/dev/null || log_warn "Talos API still synchronizing."
  fi
else
  log_warn "talosctl utility not installed locally. Skipping talosctl API queries."
fi

# Step 3: Check Sidero Omni Management Platform (if enabled)
OMNI_SERVER_JSON=$(get_tf_output_json "omni_server")
if [ "$OMNI_SERVER_JSON" != "null" ] && [ -n "$OMNI_SERVER_JSON" ] && [ "$OMNI_SERVER_JSON" != "{}" ]; then
  log_step "Step 3: Validating Sidero Omni Management Platform via SSH & Cloud-Init"
  OMNI_IP=$(echo "$OMNI_SERVER_JSON" | jq -r '.public_ip // empty')
  OMNI_NAME=$(echo "$OMNI_SERVER_JSON" | jq -r '.name // "omni"')
  OMNI_URL=$(echo "$OMNI_SERVER_JSON" | jq -r '.web_ui_url // empty')
  
  if [ -n "$OMNI_IP" ]; then
    log_info "Sidero Omni Public IP: ${OMNI_IP}"
    log_info "Sidero Omni Web Console: ${OMNI_URL}"

    SSH_KEY=$(extract_ssh_key)
    log_info "Using SSH Key: ${SSH_KEY}"

    wait_for_port "$OMNI_IP" 22 "Sidero Omni SSH" 180
    retry_command 10 5 run_ssh "$SSH_KEY" "$OMNI_IP" "hostname"
    wait_for_cloud_init "$SSH_KEY" "$OMNI_IP" "omni (${OMNI_NAME})" "" 420

    log_info "Validating Sidero Omni setup configuration & containers on ${OMNI_IP}..."
    if ! run_ssh "$SSH_KEY" "$OMNI_IP" bash -s <<'EOF'
set -euo pipefail
grep -qs '/var/lib/omni' /proc/mounts || { echo "/var/lib/omni is not mounted"; exit 1; }
for f in /var/lib/omni/docker-compose.yaml /var/lib/omni/config/tls.crt /var/lib/omni/config/tls.key /var/lib/omni/config/omni.asc; do
  test -f "$f" || { echo "Missing $f"; exit 1; }
done
if grep -q "dex:" /var/lib/omni/docker-compose.yaml; then
  test -f /var/lib/omni/config/dex.yaml || { echo "Missing /var/lib/omni/config/dex.yaml"; exit 1; }
  docker ps --filter "name=^dex$" --filter "status=running" --format '{{.Names}}' | grep -qx "dex" || {
    echo "dex container is not running"
    docker compose -f /var/lib/omni/docker-compose.yaml ps || true
    docker compose -f /var/lib/omni/docker-compose.yaml logs --tail=50 || true
    exit 1
  }
fi
systemctl is-active --quiet docker || { echo "docker service is not active"; exit 1; }
docker ps --filter "name=sidero-omni" --filter "status=running" --format '{{.Names}}' | grep -qx "sidero-omni" || {
  echo "sidero-omni container is not running"
  docker compose -f /var/lib/omni/docker-compose.yaml ps || true
  docker compose -f /var/lib/omni/docker-compose.yaml logs --tail=50 || true
  exit 1
}
EOF
    then
      log_error "Sidero Omni SSH configuration/container check failed"
      exit 1
    fi
    log_success "Sidero Omni mount, TLS/GPG config, and Docker containers verified via SSH"

    log_info "Testing Sidero Omni Web Console HTTPS port 443..."
    if wait_for_port "$OMNI_IP" 443 "Sidero Omni HTTPS UI" 240; then
      HTTP_CODE=$(curl -k -s -o /dev/null -w "%{http_code}" "https://${OMNI_IP}:443" || echo "000")
      log_info "Omni Web Console returned HTTP status: ${HTTP_CODE}"
      if [[ "$HTTP_CODE" =~ ^(200|302|301|401)$ ]]; then
        log_success "Sidero Omni Web Console is responsive"
      else
        log_warn "Sidero Omni Web Console responded with unexpected HTTP code: ${HTTP_CODE}"
      fi
    fi

    log_info "Testing SideroLink Machine Registration Port 8090..."
    if wait_for_port "$OMNI_IP" 8090 "SideroLink Registration API" 120; then
      log_success "SideroLink Machine Registration endpoint is online"
    fi
  fi
fi

# Step 4: Run Generic Kubernetes Validation if kubeconfig exists
if [ -f "$TALOS_KUBECONFIG" ]; then
  log_step "Step 4: Executing Kubernetes Cluster Health Validation"
  "${SCRIPT_DIR}/validate-cluster.sh" \
    --kubeconfig "$TALOS_KUBECONFIG" \
    --expected-nodes "$EXPECTED_NODES" \
    --distro "talos" \
    --timeout 400

  if KUBECONFIG="$TALOS_KUBECONFIG" kubectl -n kube-system get deployment cluster-autoscaler >/dev/null 2>&1; then
    log_step "Step 5: Verifying Cluster Autoscaler Deployment"
    KUBECONFIG="$TALOS_KUBECONFIG" kubectl -n kube-system rollout status deployment/cluster-autoscaler --timeout=120s
    log_success "Cluster Autoscaler deployment is healthy"
  fi

  if KUBECONFIG="$TALOS_KUBECONFIG" kubectl -n kube-system get deployment karpenter-provider-hetzner >/dev/null 2>&1; then
    log_step "Step 5: Verifying Karpenter Hetzner Provider Deployment"
    KUBECONFIG="$TALOS_KUBECONFIG" kubectl -n kube-system rollout status deployment/karpenter-provider-hetzner --timeout=120s
    KUBECONFIG="$TALOS_KUBECONFIG" kubectl get hcloudnodeclasses,nodepools
    log_success "Karpenter Hetzner Provider deployment is healthy"
  fi
else
  log_info "Kubeconfig was not fetched directly via talosctl; cluster API port 6443 verified."
fi

log_success "Talos Linux cluster validation completed successfully!"
