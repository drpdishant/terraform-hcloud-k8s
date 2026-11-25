#!/usr/bin/env bash
# ==============================================================================
# validate-rke2.sh - RKE2 HA Production Cluster Connectivity & Health Validator
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

check_prerequisites "rke2"
setup_tmp_dir

log_step "Fetching RKE2 Terraform Infrastructure Details"
LB_IP=$(get_tf_output "k8s_load_balancer_ip")
CP_SERVERS_JSON=$(get_tf_output_json "control_plane_servers")
SERVER_COUNT=$(echo "$CP_SERVERS_JSON" | jq 'length')

if [ -z "$LB_IP" ] || [ "$SERVER_COUNT" -eq 0 ]; then
  log_error "Failed to retrieve Load Balancer IP or control plane servers from Terraform output."
  log_error "Ensure 'terraform apply' has completed successfully."
  exit 1
fi

PRIMARY_CP_IP=$(echo "$CP_SERVERS_JSON" | jq -r '.[0].public_ip')
log_info "Hetzner Load Balancer IP: ${LB_IP}"
log_info "Primary Control Plane IP: ${PRIMARY_CP_IP}"
log_info "Total Control Plane Nodes: ${SERVER_COUNT}"

# Production HA Quorum Check
if [ "$SERVER_COUNT" -lt 3 ]; then
  log_warn "RKE2 detected with server_count = ${SERVER_COUNT} (< 3). Production HA requires at least 3 nodes for etcd quorum."
else
  log_success "Control plane HA quorum requirement satisfied (${SERVER_COUNT} >= 3 nodes)"
fi

log_step "Step 1: Checking RKE2 Supervisor Port 9345 & API Port 6443"
wait_for_port "$LB_IP" 9345 "RKE2 Supervisor Port (9345)" 360
wait_for_port "$LB_IP" 6443 "RKE2 Kubernetes API (Port 6443)" 360

log_step "Step 2: Checking SSH Connectivity to Primary Control Plane Node"
SSH_KEY=$(extract_ssh_key)
log_info "Using SSH Key: ${SSH_KEY}"

wait_for_port "$PRIMARY_CP_IP" 22 "Primary Control Plane SSH" 180

log_info "Testing SSH command execution on ${PRIMARY_CP_IP}..."
retry_command 10 5 run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "hostname"
log_success "SSH connection established to ${PRIMARY_CP_IP}"

log_step "Step 3: Waiting for RKE2 Installation & Systemd Service Startup"
log_info "Waiting for /etc/rancher/rke2/rke2.yaml on ${PRIMARY_CP_IP}..."
KUBECONFIG_READY=false
for i in {1..60}; do
  if run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "[ -f /etc/rancher/rke2/rke2.yaml ]"; then
    KUBECONFIG_READY=true
    break
  fi
  log_info "Waiting for rke2.yaml ($((i*5))s elapsed)..."
  sleep 5
done

if [ "$KUBECONFIG_READY" != true ]; then
  log_error "rke2.yaml was not generated on primary control plane node within 300s."
  log_info "Retrieving rke2 systemd logs for diagnosis..."
  run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "journalctl -u rke2-server.service -n 50 --no-pager 2>/dev/null || cat /var/log/cloud-init-output.log | tail -n 40"
  exit 1
fi

log_step "Step 4: Extracting & Configuring Kubeconfig"
RKE2_KUBECONFIG="${TMP_DIR}/kubeconfig-rke2.yaml"
run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "cat /etc/rancher/rke2/rke2.yaml" | \
  sed "s/127\.0\.0\.1/${LB_IP}/g" | \
  sed "s/localhost/${LB_IP}/g" > "$RKE2_KUBECONFIG"
chmod 600 "$RKE2_KUBECONFIG"
log_success "Kubeconfig written to: ${RKE2_KUBECONFIG}"

log_step "Step 5: Verifying RKE2 Service Status Across Control Plane Nodes"
for i in $(seq 0 $((SERVER_COUNT - 1))); do
  NODE_IP=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].public_ip")
  NODE_NAME=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].name")
  log_info "Checking node ${NODE_NAME} (${NODE_IP})..."
  if run_ssh "$SSH_KEY" "$NODE_IP" "systemctl is-active rke2-server >/dev/null 2>&1"; then
    log_success "Node ${NODE_NAME} rke2-server service is active"
  else
    log_warn "Node ${NODE_NAME} rke2-server service is not yet active"
  fi
done

# Step 6: Validate Agent Join Command
log_step "Step 6: Verifying RKE2 Worker Node Join Command"
JOIN_CMD=$(get_tf_output "agent_join_command")
if [[ "$JOIN_CMD" == *"RKE2_URL=https://${LB_IP}:9345"* ]]; then
  log_success "Agent join command properly targets RKE2 Supervisor on Load Balancer IP: ${JOIN_CMD}"
else
  log_warn "Agent join command output: ${JOIN_CMD}"
fi

# Step 7: Run Generic Kubernetes Cluster Validation
log_step "Step 7: Executing Kubernetes Cluster Health Validation"
"${SCRIPT_DIR}/validate-cluster.sh" \
  --kubeconfig "$RKE2_KUBECONFIG" \
  --expected-nodes "$SERVER_COUNT" \
  --distro "rke2" \
  --timeout 450

log_success "RKE2 High Availability cluster validation completed successfully!"
