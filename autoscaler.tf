locals {
  enable_autoscaler = !var.omni_only && var.enable_worker_autoscaler && var.worker_autoscaler_provider == "cluster-autoscaler" && length(var.worker_groups) > 0 && !local.is_omni_talos
  enable_karpenter  = !var.omni_only && var.enable_worker_autoscaler && var.worker_autoscaler_provider == "karpenter" && length(var.worker_groups) > 0 && (!local.is_omni_talos || local.use_omni_provider)

  autoscaler_image = var.k8s_distro == "talos" ? (
    var.talos_image != "" ? var.talos_image : (length(imager_image.talos) > 0 ? imager_image.talos[0].image_id : "")
  ) : var.os_image

  autoscaler_cluster_config = local.enable_autoscaler ? jsonencode({
    imagesForArch = {
      amd64 = local.autoscaler_image
      arm64 = local.autoscaler_image
    }
    defaultSubnetIPRange = var.subnetwork_cidr
    nodeConfigs = {
      for group_name, g in module.worker.group_metadata : group_name => {
        cloudInit     = module.worker.group_user_data[group_name]
        labels        = g.labels
        taints        = g.taint_objects
        subnetIPRange = var.subnetwork_cidr
      }
    }
  }) : ""

  autoscaler_node_args = local.enable_autoscaler ? [
    for group_name, g in module.worker.group_metadata :
    "--nodes=${g.min_count}:${g.max_count}:${upper(g.node_type)}:${upper(var.location)}:${group_name}"
  ] : []

  autoscaler_manifest = local.enable_autoscaler ? yamlencode({
    apiVersion = "v1"
    kind       = "ServiceAccount"
    metadata = {
      name      = "cluster-autoscaler"
      namespace = "kube-system"
      labels = {
        "k8s-addon" = "cluster-autoscaler.addons.k8s.io"
        "k8s-app"   = "cluster-autoscaler"
      }
    }
  }) : ""
}

resource "null_resource" "worker_autoscaler" {
  count = local.enable_autoscaler ? 1 : 0

  triggers = {
    autoscaler_tf_sha  = filesha256("${path.module}/autoscaler.tf")
    cluster_config_sha = sha256(local.autoscaler_cluster_config)
    node_args          = join(",", local.autoscaler_node_args)
    version            = var.cluster_autoscaler_version
    server_id          = hcloud_server.k8s_server[0].id
    network_id         = tostring(hcloud_network.k8s_net.id)
    firewall_id        = tostring(hcloud_firewall.k8s_fw.id)
    ssh_key_id         = tostring(hcloud_ssh_key.main.id)
    hcloud_token       = coalesce(var.karpenter_hcloud_token, var.hcloud_token)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      K8S_DISTRO         = var.k8s_distro
      CP_IP              = hcloud_server.k8s_server[0].ipv4_address
      LB_IP              = hcloud_load_balancer.k8s_lb[0].ipv4
      HCLOUD_TOKEN_VAL   = coalesce(var.karpenter_hcloud_token, var.hcloud_token)
      CLUSTER_CONFIG_B64 = base64encode(local.autoscaler_cluster_config)
      CA_IMAGE           = "registry.k8s.io/autoscaling/cluster-autoscaler:${var.cluster_autoscaler_version}"
      HCLOUD_NETWORK_ID  = tostring(hcloud_network.k8s_net.id)
      HCLOUD_FIREWALL_ID = tostring(hcloud_firewall.k8s_fw.id)
      HCLOUD_SSH_KEY_ID  = tostring(hcloud_ssh_key.main.id)
      NODE_ARGS_CSV      = join(",", local.autoscaler_node_args)
      KUBECONFIG_RAW     = var.k8s_distro == "talos" ? talos_cluster_kubeconfig.this[0].kubeconfig_raw : ""
      SSH_PRIV_KEY       = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_pem : ""
    }
    command = replace(<<-EOT
      set -euo pipefail
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT

      KC="$TMP_DIR/kubeconfig"
      if [ "$K8S_DISTRO" = "talos" ]; then
        printf '%s\n' "$KUBECONFIG_RAW" > "$KC"
      else
        SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
        if [ -n "$SSH_PRIV_KEY" ]; then
          printf '%s\n' "$SSH_PRIV_KEY" > "$TMP_DIR/id_key"
          chmod 600 "$TMP_DIR/id_key"
          SSH_OPTS="$SSH_OPTS -i $TMP_DIR/id_key"
        fi
        REMOTE_KC=$([ "$K8S_DISTRO" = "k3s" ] && echo "/etc/rancher/k3s/k3s.yaml" || echo "/etc/rancher/rke2/rke2.yaml")
        for i in $(seq 1 30); do
          if ssh $SSH_OPTS "root@$CP_IP" "test -f $REMOTE_KC" 2>/dev/null; then
            ssh $SSH_OPTS "root@$CP_IP" "cat $REMOTE_KC" | sed "s/127.0.0.1/$LB_IP/g" > "$KC"
            break
          fi
          sleep 5
        done
      fi
      chmod 600 "$KC"

      export KUBECONFIG="$KC"
      until kubectl get nodes >/dev/null 2>&1; do
        sleep 3
      done

      printf '%s' "$CLUSTER_CONFIG_B64" | base64 -d > "$TMP_DIR/cluster-config.json"

      kubectl -n kube-system create secret generic hcloud-autoscaler \
        --from-literal="token=$HCLOUD_TOKEN_VAL" \
        --from-file="cluster-config.json=$TMP_DIR/cluster-config.json" \
        --dry-run=client -o yaml | kubectl apply -f -

      NODE_ARGS_YAML=""
      IFS=',' read -ra ARGS_ARR <<< "$NODE_ARGS_CSV"
      for arg in "$${ARGS_ARR[@]}"; do
        NODE_ARGS_YAML="$${NODE_ARGS_YAML}            - $arg"$'\n'
      done

      cat <<YAML | kubectl apply -f -
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: cluster-autoscaler
  namespace: kube-system
  labels:
    k8s-addon: cluster-autoscaler.addons.k8s.io
    k8s-app: cluster-autoscaler
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: cluster-autoscaler
  labels:
    k8s-addon: cluster-autoscaler.addons.k8s.io
    k8s-app: cluster-autoscaler
rules:
  - apiGroups: [""]
    resources: ["events", "endpoints"]
    verbs: ["create", "patch"]
  - apiGroups: [""]
    resources: ["pods/eviction"]
    verbs: ["create"]
  - apiGroups: [""]
    resources: ["pods/status"]
    verbs: ["update"]
  - apiGroups: [""]
    resources: ["endpoints"]
    resourceNames: ["cluster-autoscaler"]
    verbs: ["get", "update"]
  - apiGroups: [""]
    resources: ["nodes"]
    verbs: ["watch", "list", "get", "update"]
  - apiGroups: [""]
    resources: ["namespaces", "pods", "services", "replicationcontrollers", "persistentvolumeclaims", "persistentvolumes"]
    verbs: ["watch", "list", "get"]
  - apiGroups: ["extensions"]
    resources: ["replicasets", "daemonsets"]
    verbs: ["watch", "list", "get"]
  - apiGroups: ["policy"]
    resources: ["poddisruptionbudgets"]
    verbs: ["watch", "list"]
  - apiGroups: ["apps"]
    resources: ["statefulsets", "replicasets", "daemonsets"]
    verbs: ["watch", "list", "get"]
  - apiGroups: ["storage.k8s.io"]
    resources: ["storageclasses", "csinodes", "csistoragecapacities", "csidrivers", "volumeattachments"]
    verbs: ["watch", "list", "get"]
  - apiGroups: ["resource.k8s.io"]
    resources: ["resourceslices", "resourceclaims", "deviceclasses"]
    verbs: ["watch", "list", "get"]
  - apiGroups: ["batch", "extensions"]
    resources: ["jobs"]
    verbs: ["get", "list", "watch", "patch"]
  - apiGroups: ["coordination.k8s.io"]
    resources: ["leases"]
    verbs: ["create"]
  - apiGroups: ["coordination.k8s.io"]
    resourceNames: ["cluster-autoscaler"]
    resources: ["leases"]
    verbs: ["get", "update"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: cluster-autoscaler
  namespace: kube-system
  labels:
    k8s-addon: cluster-autoscaler.addons.k8s.io
    k8s-app: cluster-autoscaler
rules:
  - apiGroups: [""]
    resources: ["configmaps"]
    verbs: ["create", "list", "watch"]
  - apiGroups: [""]
    resources: ["configmaps"]
    resourceNames: ["cluster-autoscaler-status", "cluster-autoscaler-priority-expander"]
    verbs: ["delete", "get", "update", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: cluster-autoscaler
  labels:
    k8s-addon: cluster-autoscaler.addons.k8s.io
    k8s-app: cluster-autoscaler
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-autoscaler
subjects:
  - kind: ServiceAccount
    name: cluster-autoscaler
    namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: cluster-autoscaler
  namespace: kube-system
  labels:
    k8s-addon: cluster-autoscaler.addons.k8s.io
    k8s-app: cluster-autoscaler
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: cluster-autoscaler
subjects:
  - kind: ServiceAccount
    name: cluster-autoscaler
    namespace: kube-system
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cluster-autoscaler
  namespace: kube-system
  labels:
    app: cluster-autoscaler
spec:
  replicas: 1
  selector:
    matchLabels:
      app: cluster-autoscaler
  template:
    metadata:
      labels:
        app: cluster-autoscaler
    spec:
      hostNetwork: true
      dnsPolicy: Default
      serviceAccountName: cluster-autoscaler
      tolerations:
        - effect: NoSchedule
          key: node-role.kubernetes.io/control-plane
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions:
                  - key: node-role.kubernetes.io/control-plane
                    operator: Exists
      containers:
        - name: cluster-autoscaler
          image: $CA_IMAGE
          imagePullPolicy: IfNotPresent
          resources:
            requests:
              cpu: 100m
              memory: 300Mi
            limits:
              cpu: 200m
              memory: 500Mi
          command:
            - ./cluster-autoscaler
            - --cloud-provider=hetzner
            - --stderrthreshold=info
            - --v=4
            - --scale-down-unneeded-time=2m
            - --scale-down-delay-after-add=2m
$NODE_ARGS_YAML          env:
            - name: HCLOUD_TOKEN
              valueFrom:
                secretKeyRef:
                  name: hcloud-autoscaler
                  key: token
            - name: HCLOUD_CLUSTER_CONFIG_FILE
              value: /etc/cluster-autoscaler/cluster-config.json
            - name: HCLOUD_NETWORK
              value: "$HCLOUD_NETWORK_ID"
            - name: HCLOUD_FIREWALL
              value: "$HCLOUD_FIREWALL_ID"
            - name: HCLOUD_SSH_KEY
              value: "$HCLOUD_SSH_KEY_ID"
            - name: HCLOUD_PUBLIC_IPV4
              value: "${var.enable_nat_gateway ? "false" : "true"}"
            - name: HCLOUD_PUBLIC_IPV6
              value: "false"
          volumeMounts:
            - name: cluster-config
              mountPath: /etc/cluster-autoscaler
              readOnly: true
      volumes:
        - name: cluster-config
          secret:
            secretName: hcloud-autoscaler
            items:
              - key: cluster-config.json
                path: cluster-config.json
YAML

      kubectl -n kube-system rollout status deployment/cluster-autoscaler --timeout=180s
    EOT
    , "\r", "")
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    command = replace(<<-EOT
      set -euo pipefail
      TOKEN="${self.triggers.hcloud_token}"
      NET_ID="${self.triggers.network_id}"
      if [ -z "$TOKEN" ] || [ -z "$NET_ID" ]; then
        exit 0
      fi
      # Delete any autoscaler-provisioned servers attached to this cluster network before destroying network
      SERVER_IDS=$(curl -sf -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers?label_selector=hcloud/node-group,!managed-by" | jq -r --arg net "$NET_ID" '.servers[] | select(.private_net[]?.network == ($net | tonumber)) | .id' 2>/dev/null || true)
      for sid in $SERVER_IDS; do
        echo "Deleting autoscaled Hetzner server $sid..."
        curl -sf -X DELETE -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers/$sid" >/dev/null || true
      done
    EOT
    , "\r", "")
  }

  depends_on = [
    hcloud_server.k8s_server,
    hcloud_server.k8s_worker,
    talos_cluster_kubeconfig.this,
    null_resource.cilium,
    null_resource.control_plane_nat,
  ]
}

module "karpenter_worker" {
  count  = local.enable_karpenter ? 1 : 0
  source = "./modules/karpenter-worker"

  cluster_name                  = local.cluster_prefix
  hcloud_token                  = coalesce(var.karpenter_hcloud_token, var.hcloud_token)
  k8s_distro                    = var.k8s_distro
  talos_version                 = var.talos_version
  talos_schematic_id            = var.talos_image == "" ? var.talos_schematic_id : ""
  placement_group_strategy      = var.karpenter_placement_group_strategy
  os_image                      = var.os_image
  location                      = var.location
  fallback_locations            = var.karpenter_fallback_locations
  network_id                    = tostring(hcloud_network.k8s_net.id)
  firewall_id                   = tostring(hcloud_firewall.k8s_fw.id)
  ssh_key_id                    = tostring(hcloud_ssh_key.main.id)
  karpenter_version             = var.karpenter_version
  enable_public_ipv4            = !var.enable_nat_gateway
  cp_ip                         = hcloud_server.k8s_server[0].ipv4_address
  lb_ip                         = hcloud_load_balancer.k8s_lb[0].ipv4
  kubeconfig_raw                = var.k8s_distro == "talos" && !local.is_omni_talos ? talos_cluster_kubeconfig.this[0].kubeconfig_raw : ""
  ssh_private_key               = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_pem : ""
  group_metadata                = module.worker.group_metadata
  group_user_data               = local.use_omni_provider ? local.omni_karpenter_user_data : module.worker.group_user_data
  omni_cluster_name             = local.use_omni_provider ? var.cluster_name : ""
  omni_endpoint                 = local.use_omni_provider ? local.omni_provider_endpoint : ""
  omni_service_account_key      = local.use_omni_provider ? var.omni_service_account_key : ""
  omni_insecure_skip_tls_verify = var.omni_insecure_skip_tls_verify

  depends_on = [
    hcloud_server.k8s_server,
    hcloud_server.k8s_worker,
    talos_cluster_kubeconfig.this,
    omni_cluster_wait.this,
    omni_machine_class.karpenter,
    omni_machine_set.karpenter,
    omni_kubernetes_manifest.hcloud_ccm,
    omni_kubernetes_manifest.hcloud_csi,
    null_resource.omni_flannel_patch,
    null_resource.cilium,
    null_resource.control_plane_nat,
  ]
}
