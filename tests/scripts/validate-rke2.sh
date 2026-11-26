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
DS_SERVER_JSON=$(get_tf_output_json "datastore_server")
SERVER_COUNT=$(echo "$CP_SERVERS_JSON" | jq 'length')
WORKER_COUNT=$(get_tf_output_json "worker_servers" | jq 'length // 0')
EXPECTED_NODES=$((SERVER_COUNT + WORKER_COUNT))

if [ -z "$LB_IP" ] || [ "$SERVER_COUNT" -eq 0 ]; then
  log_error "Failed to retrieve Load Balancer IP or control plane servers from Terraform output."
  log_error "Ensure 'terraform apply' has completed successfully."
  exit 1
fi

PRIMARY_CP_IP=$(echo "$CP_SERVERS_JSON" | jq -r '.[0].public_ip')
USE_EXTERNAL_DB=false
if [ "$DS_SERVER_JSON" != "null" ] && [ -n "$DS_SERVER_JSON" ] && [ "$DS_SERVER_JSON" != "{}" ]; then
  USE_EXTERNAL_DB=true
fi

log_info "Hetzner Load Balancer IP: ${LB_IP}"
log_info "Primary Control Plane IP: ${PRIMARY_CP_IP}"
log_info "Total Control Plane Nodes: ${SERVER_COUNT}"
log_info "Total Worker Nodes: ${WORKER_COUNT}"
log_info "External Datastore Enabled: ${USE_EXTERNAL_DB}"

# Production HA Quorum Check
if [ "$SERVER_COUNT" -lt 3 ]; then
  log_warn "RKE2 detected with server_count = ${SERVER_COUNT} (< 3). Production HA requires at least 3 nodes for etcd quorum."
else
  log_success "Control plane HA quorum requirement satisfied (${SERVER_COUNT} >= 3 nodes)"
fi

log_step "Step 1: Extracting SSH Key & Validating Nodes via SSH"
SSH_KEY=$(extract_ssh_key)
log_info "Using SSH Key: ${SSH_KEY}"

if [ "$USE_EXTERNAL_DB" = true ]; then
  DS_IP=$(echo "$DS_SERVER_JSON" | jq -r '.public_ip')
  DS_NAME=$(echo "$DS_SERVER_JSON" | jq -r '.name')
  validate_datastore_node "$SSH_KEY" "$DS_IP" "$DS_NAME"
fi

log_step "Step 2: Watching Cloud-Init & Checking RKE2 Configuration on Control Plane Nodes"
for i in $(seq 0 $((SERVER_COUNT - 1))); do
  NODE_IP=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].public_ip")
  NODE_PRIV_IP=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].private_ip")
  NODE_NAME=$(echo "$CP_SERVERS_JSON" | jq -r ".[$i].name")
  IS_ADDITIONAL=false
  [ "$i" -gt 0 ] && IS_ADDITIONAL=true

  wait_for_port "$NODE_IP" 22 "${NODE_NAME} SSH" 180
  retry_command 10 5 run_ssh "$SSH_KEY" "$NODE_IP" "hostname"
  wait_for_cloud_init "$SSH_KEY" "$NODE_IP" "$NODE_NAME" "/var/log/k8s-cloud-init.log" 420
  validate_k8s_node_config "$SSH_KEY" "$NODE_IP" "$NODE_NAME" "rke2" "$LB_IP" "$NODE_PRIV_IP" "rke2-server" "$IS_ADDITIONAL" "$USE_EXTERNAL_DB"
done

log_step "Step 3: Checking RKE2 Supervisor Port 9345 & API Port 6443"
wait_for_port "$LB_IP" 9345 "RKE2 Supervisor Port (9345)" 360
wait_for_port "$LB_IP" 6443 "RKE2 Kubernetes API (Port 6443)" 360

log_step "Step 4: Extracting & Configuring Kubeconfig"
RKE2_KUBECONFIG="${TMP_DIR}/kubeconfig-rke2.yaml"
if ! run_ssh "$SSH_KEY" "$PRIMARY_CP_IP" "cat /etc/rancher/rke2/rke2.yaml" | \
  sed "s/127\.0\.0\.1/${LB_IP}/g" | \
  sed "s/localhost/${LB_IP}/g" > "$RKE2_KUBECONFIG"; then
  log_error "Failed to extract /etc/rancher/rke2/rke2.yaml from ${PRIMARY_CP_IP}"
  exit 1
fi
chmod 600 "$RKE2_KUBECONFIG"
log_success "Kubeconfig written to: ${RKE2_KUBECONFIG}"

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
  --expected-nodes "$EXPECTED_NODES" \
  --distro "rke2" \
  --timeout 450

if KUBECONFIG="$RKE2_KUBECONFIG" kubectl -n kube-system get deployment karpenter-provider-hetzner >/dev/null 2>&1; then
  log_step "Step 8: Verifying Karpenter Hetzner Provider Deployment"
  KUBECONFIG="$RKE2_KUBECONFIG" kubectl -n kube-system rollout status deployment/karpenter-provider-hetzner --timeout=120s
  KUBECONFIG="$RKE2_KUBECONFIG" kubectl get hcloudnodeclasses,nodepools
  log_success "Karpenter Hetzner Provider deployment is healthy"
fi

log_success "RKE2 High Availability cluster validation completed successfully!"
