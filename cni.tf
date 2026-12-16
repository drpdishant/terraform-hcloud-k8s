resource "random_password" "hcloud_csi_encryption" {
  count   = !var.omni_only && var.k8s_distro == "talos" && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption && nonsensitive(var.hcloud_csi_encryption_passphrase == "") ? 1 : 0
  length  = 32
  special = false
}

locals {
  effective_hcloud_csi_passphrase = !var.omni_only && var.k8s_distro == "talos" && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption ? (
    nonsensitive(var.hcloud_csi_encryption_passphrase != "") ? var.hcloud_csi_encryption_passphrase : random_password.hcloud_csi_encryption[0].result
  ) : ""

  hcloud_csi_encryption_manifest = !var.omni_only && var.k8s_distro == "talos" && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption ? join("\n---\n", [
    yamlencode({
      apiVersion = "v1"
      kind       = "Secret"
      metadata = {
        name      = "hcloud-csi-encryption"
        namespace = "kube-system"
      }
      type = "Opaque"
      stringData = {
        "encryption-passphrase" = local.effective_hcloud_csi_passphrase
      }
    }),
    yamlencode({
      apiVersion = "storage.k8s.io/v1"
      kind       = "StorageClass"
      metadata = merge(
        {
          name = var.hcloud_csi_encrypted_storage_class_name
        },
        var.hcloud_csi_encrypted_storage_class_default ? {
          annotations = {
            "storageclass.kubernetes.io/is-default-class" = "true"
          }
        } : {}
      )
      provisioner          = "csi.hetzner.cloud"
      reclaimPolicy        = "Delete"
      volumeBindingMode    = "WaitForFirstConsumer"
      allowVolumeExpansion = true
      parameters = {
        "csi.storage.k8s.io/node-publish-secret-name"      = "hcloud-csi-encryption"
        "csi.storage.k8s.io/node-publish-secret-namespace" = "kube-system"
      }
    })
  ]) : ""
}

# Install Cilium CNI via Helm for Talos (standalone) and K3s (RKE2 uses built-in rke2-cilium)
resource "null_resource" "cilium" {
  count = !var.omni_only && ((var.k8s_distro == "talos" && !local.is_omni_talos) || var.k8s_distro == "k3s") ? 1 : 0

  triggers = {
    cni_tf_sha                     = filesha256("${path.module}/cni.tf")
    cilium_version                 = var.cilium_version
    server_id                      = hcloud_server.k8s_server[0].id
    k8s_distro                     = var.k8s_distro
    server_count                   = var.server_count
    enable_hcloud_ccm              = var.enable_hcloud_ccm
    enable_hcloud_csi_encryption   = var.enable_hcloud_csi_encryption
    hcloud_csi_encryption_manifest = sha256(local.hcloud_csi_encryption_manifest)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      K8S_DISTRO                         = var.k8s_distro
      CP_IP                              = hcloud_server.k8s_server[0].ipv4_address
      LB_IP                              = hcloud_load_balancer.k8s_lb[0].ipv4
      CILIUM_VERSION                     = var.cilium_version
      OPERATOR_REPLICAS                  = var.server_count >= 2 ? "2" : "1"
      ENABLE_HCLOUD_CCM                  = var.enable_hcloud_ccm ? "true" : "false"
      ENABLE_HCLOUD_CSI_ENCRYPTION       = var.enable_hcloud_csi_encryption ? "true" : "false"
      HCLOUD_CSI_ENCRYPTION_MANIFEST_B64 = base64encode(local.hcloud_csi_encryption_manifest)
      HCLOUD_TOKEN_VAL                   = coalesce(var.karpenter_hcloud_token, var.hcloud_token)
      HCLOUD_NETWORK_ID                  = tostring(hcloud_network.k8s_net.id)
      KUBECONFIG_RAW                     = var.k8s_distro == "talos" ? talos_cluster_kubeconfig.this[0].kubeconfig_raw : ""
      SSH_PRIV_KEY                       = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_pem : ""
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
        for i in $(seq 1 30); do
          if ssh $SSH_OPTS "root@$CP_IP" "test -f /etc/rancher/k3s/k3s.yaml" 2>/dev/null; then
            ssh $SSH_OPTS "root@$CP_IP" "cat /etc/rancher/k3s/k3s.yaml" | sed "s/127.0.0.1/$LB_IP/g" > "$KC"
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

      helm repo add cilium https://helm.cilium.io/ --force-update >/dev/null

      EXTRA_ARGS=()
      if [ "$K8S_DISTRO" = "talos" ]; then
        EXTRA_ARGS+=(
          --set "kubeProxyReplacement=true"
          --set "cgroup.autoMount.enabled=false"
          --set "cgroup.hostRoot=/sys/fs/cgroup"
          --set "securityContext.capabilities.ciliumAgent={CHOWN,KILL,NET_ADMIN,NET_RAW,IPC_LOCK,SYS_ADMIN,SYS_RESOURCE,DAC_OVERRIDE,FOWNER,SETGID,SETUID}"
          --set "securityContext.capabilities.cleanCiliumState={NET_ADMIN,SYS_ADMIN,SYS_RESOURCE}"
          --set "k8sServiceHost=127.0.0.1"
          --set "k8sServicePort=7445"
        )
      fi

      helm upgrade --install cilium cilium/cilium \
        --version "$CILIUM_VERSION" \
        --namespace kube-system \
        --set "ipam.mode=kubernetes" \
        --set "operator.replicas=$OPERATOR_REPLICAS" \
        "$${EXTRA_ARGS[@]}" \
        --wait --timeout 300s

      if [ "$K8S_DISTRO" = "talos" ] && [ "$ENABLE_HCLOUD_CCM" = "true" ]; then
        kubectl -n kube-system create secret generic hcloud \
          --from-literal="token=$HCLOUD_TOKEN_VAL" \
          --from-literal="network=$HCLOUD_NETWORK_ID" \
          --dry-run=client -o yaml | kubectl apply -f -

        helm repo add hcloud https://charts.hetzner.cloud --force-update >/dev/null

        helm upgrade --install hcloud-cloud-controller-manager hcloud/hcloud-cloud-controller-manager \
          --namespace kube-system \
          --set "networking.enabled=true" \
          --set-string "env.HCLOUD_NETWORK_ROUTES_ENABLED.value=false" \
          --wait --timeout 180s

        helm upgrade --install hcloud-csi hcloud/hcloud-csi \
          --namespace kube-system \
          --set "controller.tolerations[0].key=node-role.kubernetes.io/control-plane" \
          --set "controller.tolerations[0].operator=Exists" \
          --set "controller.tolerations[0].effect=NoSchedule" \
          --wait --timeout 180s

        if [ "$ENABLE_HCLOUD_CSI_ENCRYPTION" = "true" ]; then
          printf '%s' "$HCLOUD_CSI_ENCRYPTION_MANIFEST_B64" | base64 -d | kubectl apply -f -
        fi
      fi
    EOT
    , "\r", "")
  }

  depends_on = [
    hcloud_server.k8s_server,
    hcloud_server.k8s_worker,
    talos_cluster_kubeconfig.this,
  ]
}
