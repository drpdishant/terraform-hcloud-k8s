#!/usr/bin/env bash
# ==============================================================================
# validate-k3s.sh - K3s Distribution Cluster Connectivity & Health Validator
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

check_prerequisites "k3s"
setup_tmp_dir

log_step "Fetching K3s Terraform Infrastructure Details"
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

log_step "Step 1: Checking Load Balancer K8s API Port 6443"
wait_for_port "$LB_IP" 6443 "K3s Kubernetes API (Port 6443)" 360

log_step "Step 2: Checking SSH Connectivity to Control Plane Node"
SSH_KEY=$(extract_ssh_key)
log_info "Using SSH Key: ${SSH_KEY}"

wait_for_port "$PRIMARY_CP_IP" 22 "Control Plane Node 1 SSH" 180

log_info "Testing SSH command execution on ${PRIMARY_CP_IP}..."
retry_command 10 5 run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "hostname"
log_success "SSH connection established to ${PRIMARY_CP_IP}"

log_step "Step 3: Waiting for K3s Installation & Cloud-Init Completion"
log_info "Waiting for /etc/rancher/k3s/k3s.yaml to be generated on ${PRIMARY_CP_IP}..."
KUBECONFIG_READY=false
for i in {1..40}; do
  if run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "[ -f /etc/rancher/k3s/k3s.yaml ]"; then
    KUBECONFIG_READY=true
    break
  fi
  log_info "Waiting for k3s.yaml ($((i*5))s elapsed)..."
  sleep 5
done

if [ "$KUBECONFIG_READY" != true ]; then
  log_error "k3s.yaml was not generated on primary control plane node within 200s."
  log_info "Retrieving cloud-init execution log for diagnosis..."
  run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "cat /var/log/k8s-cloud-init.log 2>/dev/null || cat /var/log/cloud-init-output.log | tail -n 40"
  exit 1
fi

log_step "Step 4: Extracting & Configuring Kubeconfig"
K3S_KUBECONFIG="${TMP_DIR}/kubeconfig-k3s.yaml"
run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "cat /etc/rancher/k3s/k3s.yaml" | \
  sed "s/127\.0\.0\.1/${LB_IP}/g" | \
  sed "s/localhost/${LB_IP}/g" > "$K3S_KUBECONFIG"
chmod 600 "$K3S_KUBECONFIG"
log_success "Kubeconfig written to: ${K3S_KUBECONFIG}"

log_step "Step 5: Verifying K3s Service Status across Control Plane Nodes"
for i in $(seq 0 $((SERVER_COUNT - 1))); do
  NODE_IP=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].public_ip")
  NODE_NAME=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].name")
  log_info "Checking node ${NODE_NAME} (${NODE_IP})..."
  if run_ssh "$SSH_KEY" "$NODE_IP" "systemctl is-active k3s >/dev/null 2>&1"; then
    log_success "Node ${NODE_NAME} k3s service is active"
  else
    log_warn "Node ${NODE_NAME} k3s service is not yet active"
  fi
done

# Step 6: Validate Agent Join Command
log_step "Step 6: Verifying Worker Node Join Command"
JOIN_CMD=$(get_tf_output "agent_join_command")
if [[ "$JOIN_CMD" == *"K3S_URL=https://${LB_IP}:6443"* ]]; then
  log_success "Agent join command properly targets Load Balancer IP: ${JOIN_CMD}"
else
  log_warn "Agent join command output: ${JOIN_CMD}"
fi

# Step 7: Run Generic Kubernetes Cluster Validation
log_step "Step 7: Executing Kubernetes Cluster Health Validation"
"${SCRIPT_DIR}/validate-cluster.sh" \
  --kubeconfig "$K3S_KUBECONFIG" \
  --expected-nodes "$SERVER_COUNT" \
  --distro "k3s"

log_success "K3s cluster validation completed successfully!"
