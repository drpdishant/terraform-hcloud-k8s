locals {
  helm_chart_version = trimprefix(var.karpenter_version, "v")

  node_pools = {
    for group_name, g in var.group_metadata : group_name => {
      node_type           = g.node_type
      fallback_node_types = g.fallback_node_types
      locations           = distinct(concat([var.location], length(g.fallback_locations) > 0 ? g.fallback_locations : var.fallback_locations))
      arch                = startswith(g.node_type, "cax") ? "arm64" : "amd64"
      max_count           = g.max_count
      labels              = g.labels
      taint_objects       = g.taint_objects
    }
  }

  helm_values_yaml = yamlencode({
    clusterName = var.cluster_name
    auth = {
      secretRef = {
        name = "hcloud-token"
        key  = "token"
      }
    }
    tolerations = [
      {
        key    = "node-role.kubernetes.io/control-plane"
        effect = "NoSchedule"
      }
    ]
    affinity = {
      nodeAffinity = {
        requiredDuringSchedulingIgnoredDuringExecution = {
          nodeSelectorTerms = [
            {
              matchExpressions = [
                {
                  key      = "node-role.kubernetes.io/control-plane"
                  operator = "Exists"
                }
              ]
            }
          ]
        }
      }
    }
  })

  node_classes_and_pools_yaml = join("\n---\n", flatten([
    for group_name, p in local.node_pools : [
      yamlencode({
        apiVersion = "karpenter.hetzner.cloud/v1"
        kind       = "HCloudNodeClass"
        metadata = {
          name = group_name
        }
        spec = {
          locations              = p.locations
          networkID              = tonumber(var.network_id)
          firewallIDs            = [tonumber(var.firewall_id)]
          sshKeyIDs              = [tonumber(var.ssh_key_id)]
          enablePublicIPv4       = var.enable_public_ipv4
          enablePublicIPv6       = false
          placementGroupStrategy = var.placement_group_strategy
          imageSelector = merge(
            {
              family = var.k8s_distro == "talos" ? "talos" : "ubuntu"
            },
            var.k8s_distro == "talos" ? {
              selector = merge(
                {
                  os      = "talos"
                  version = var.talos_version
                  arch    = p.arch == "arm64" ? "arm" : "x86"
                },
                var.talos_schematic_id != "" ? {
                  schematic = substr(var.talos_schematic_id, 0, 12)
                } : {}
              )
            } : {},
            var.k8s_distro != "talos" ? {
              version = startswith(var.os_image, "ubuntu-") ? trimprefix(var.os_image, "ubuntu-") : var.os_image
            } : {}
          )
          userDataSecretRef = {
            name      = "karpenter-userdata-${group_name}"
            namespace = "kube-system"
            key       = "userData"
          }
        }
      }),
      yamlencode({
        apiVersion = "karpenter.sh/v1"
        kind       = "NodePool"
        metadata = {
          name = group_name
        }
        spec = {
          template = {
            metadata = {
              labels = p.labels
            }
            spec = merge(
              {
                nodeClassRef = {
                  group = "karpenter.hetzner.cloud"
                  kind  = "HCloudNodeClass"
                  name  = group_name
                }
                requirements = [
                  {
                    key      = "kubernetes.io/arch"
                    operator = "In"
                    values   = [p.arch]
                  },
                  {
                    key      = "karpenter.sh/capacity-type"
                    operator = "In"
                    values   = ["on-demand"]
                  },
                  {
                    key      = "node.kubernetes.io/instance-type"
                    operator = "In"
                    values   = distinct(concat([p.node_type], p.fallback_node_types))
                  }
                ]
              },
              length(p.taint_objects) > 0 ? { taints = p.taint_objects } : {}
            )
          }
          limits = {
            nodes = tostring(p.max_count)
          }
          disruption = {
            consolidationPolicy = "WhenEmptyOrUnderutilized"
            consolidateAfter    = "1m"
          }
        }
      })
    ]
  ]))
  secrets_yaml = join("\n---\n", concat(
    [
      yamlencode({
        apiVersion = "v1"
        kind       = "Secret"
        metadata = {
          name      = "hcloud-token"
          namespace = "kube-system"
        }
        type = "Opaque"
        stringData = {
          token = var.hcloud_token
        }
      })
    ],
    [
      for group_name, ud in var.group_user_data : yamlencode({
        apiVersion = "v1"
        kind       = "Secret"
        metadata = {
          name      = "karpenter-userdata-${group_name}"
          namespace = "kube-system"
        }
        type = "Opaque"
        stringData = {
          userData = ud
        }
      })
    ]
  ))
}

resource "null_resource" "karpenter" {
  count = var.omni_cluster_name == "" ? 1 : 0
  triggers = {
    main_tf_sha       = filesha256("${path.module}/main.tf")
    helm_values_sha   = sha256(local.helm_values_yaml)
    pools_sha         = sha256(local.node_classes_and_pools_yaml)
    userdata_sha      = sha256(jsonencode(var.group_user_data))
    karpenter_version = var.karpenter_version
    network_id        = var.network_id
    hcloud_token      = var.hcloud_token
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      K8S_DISTRO        = var.k8s_distro
      CP_IP             = var.cp_ip
      LB_IP             = var.lb_ip
      HCLOUD_TOKEN_VAL  = var.hcloud_token
      KUBECONFIG_RAW    = var.kubeconfig_raw
      SSH_PRIV_KEY      = var.ssh_private_key
      OMNI_CLUSTER_NAME = var.omni_cluster_name
      OMNI_ENDPOINT_URL = var.omni_endpoint
      OMNI_SA_KEY       = var.omni_service_account_key
      OMNI_INSECURE     = var.omni_insecure_skip_tls_verify ? "true" : "false"
      CHART_VERSION     = local.helm_chart_version
      HELM_VALUES_B64   = base64encode(local.helm_values_yaml)
      POOLS_YAML_B64    = base64encode(local.node_classes_and_pools_yaml)
      USERDATA_JSON_B64 = base64encode(jsonencode(var.group_user_data))
    }
    command = replace(<<-EOT
      set -euo pipefail
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT
      export PATH="$TMP_DIR:$PATH"

      ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
      if ! command -v kubectl >/dev/null 2>&1; then
        KUBECTL_VER=$(curl -sfL https://dl.k8s.io/release/stable.txt)
        curl -sfL "https://dl.k8s.io/release/$${KUBECTL_VER}/bin/linux/$${ARCH}/kubectl" -o "$TMP_DIR/kubectl"
        chmod +x "$TMP_DIR/kubectl"
      fi
      if ! command -v helm >/dev/null 2>&1; then
        curl -sfL "https://get.helm.sh/helm-v3.17.1-linux-$${ARCH}.tar.gz" | tar -xz -C "$TMP_DIR"
        mv "$TMP_DIR/linux-$${ARCH}/helm" "$TMP_DIR/helm"
        chmod +x "$TMP_DIR/helm"
      fi
      if ! command -v jq >/dev/null 2>&1; then
        curl -sfL "https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-$${ARCH}" -o "$TMP_DIR/jq"
        chmod +x "$TMP_DIR/jq"
      fi

      KC="$TMP_DIR/kubeconfig"
      if [ -n "$OMNI_CLUSTER_NAME" ] && [ -z "$KUBECONFIG_RAW" ]; then
        if ! command -v omnictl >/dev/null 2>&1; then
          curl -sfL "https://github.com/siderolabs/omni/releases/download/v1.13.3/omnictl-linux-$${ARCH}" -o "$TMP_DIR/omnictl"
          chmod +x "$TMP_DIR/omnictl"
        fi
        OMNI_TLS_FLAG=""
        if [ "$OMNI_INSECURE" = "true" ]; then
          OMNI_TLS_FLAG="--insecure-skip-tls-verify"
        fi
        export OMNI_ENDPOINT="$OMNI_ENDPOINT_URL"
        export OMNI_SERVICE_ACCOUNT_KEY="$OMNI_SA_KEY"
        omnictl $OMNI_TLS_FLAG kubeconfig -c "$OMNI_CLUSTER_NAME" --service-account --user terraform-karpenter --ttl 1h -m=false --force "$KC"
        if [ "$OMNI_INSECURE" = "true" ]; then
          CLUSTER_CTX=$(kubectl --kubeconfig="$KC" config view --minify -o jsonpath='{.clusters[0].name}')
          kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority-data" >/dev/null 2>&1 || true
          kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority" >/dev/null 2>&1 || true
          kubectl --kubeconfig="$KC" config set-cluster "$CLUSTER_CTX" --insecure-skip-tls-verify=true >/dev/null
        fi
      elif [ "$K8S_DISTRO" = "talos" ]; then
        printf '%s\n' "$KUBECONFIG_RAW" > "$KC"
      else
        SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
        if [ -n "$SSH_PRIV_KEY" ]; then
          printf '%s\n' "$SSH_PRIV_KEY" > "$TMP_DIR/id_key"
          chmod 600 "$TMP_DIR/id_key"
          SSH_OPTS="$SSH_OPTS -i $TMP_DIR/id_key"
        fi
        REMOTE_KC=$([ "$K8S_DISTRO" = "k3s" ] && echo "/etc/rancher/k3s/k3s.yaml" || echo "/etc/rancher/rke2/rke2.yaml")
        for i in $(seq 1 90); do
          if ssh $SSH_OPTS "root@$CP_IP" "test -f $REMOTE_KC" 2>/dev/null; then
            ssh $SSH_OPTS "root@$CP_IP" "cat $REMOTE_KC" | sed "s/127.0.0.1/$LB_IP/g" > "$KC"
            break
          fi
          sleep 5
        done
      fi
      chmod 600 "$KC"

      export KUBECONFIG="$KC"
      for i in $(seq 1 60); do
        if kubectl get nodes >/dev/null 2>&1; then
          break
        fi
        if [ "$i" -eq 60 ]; then
          kubectl get nodes
          exit 1
        fi
        sleep 3
      done

      kubectl -n kube-system create secret generic hcloud-token \
        --from-literal="token=$HCLOUD_TOKEN_VAL" \
        --dry-run=client -o yaml | kubectl apply -f -

      printf '%s' "$USERDATA_JSON_B64" | base64 -d > "$TMP_DIR/userdata.json"
      for group in $(jq -r 'keys[]' "$TMP_DIR/userdata.json"); do
        jq -r --arg g "$group" '.[$g]' "$TMP_DIR/userdata.json" > "$TMP_DIR/ud-$group"
        kubectl -n kube-system create secret generic "karpenter-userdata-$group" \
          --from-file="userData=$TMP_DIR/ud-$group" \
          --dry-run=client -o yaml | kubectl apply -f -
      done

      printf '%s' "$HELM_VALUES_B64" | base64 -d > "$TMP_DIR/values.yaml"
      helm upgrade --install karpenter-provider-hetzner \
        oci://ghcr.io/stubbi/charts/karpenter-provider-hetzner \
        --version "$CHART_VERSION" \
        --namespace kube-system \
        -f "$TMP_DIR/values.yaml" \
        --wait --timeout 180s

      kubectl -n kube-system patch deployment karpenter-provider-hetzner \
        --type=merge \
        -p '{"spec":{"template":{"spec":{"hostNetwork":true,"dnsPolicy":"Default"}}}}'
      kubectl -n kube-system rollout status deployment/karpenter-provider-hetzner --timeout=180s

      printf '%s' "$POOLS_YAML_B64" | base64 -d | kubectl apply -f -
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
      SERVER_IDS=$(curl -sf -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers?label_selector=karpenter.sh/nodeclaim,!managed-by" | jq -r --arg net "$NET_ID" '.servers[] | select(.private_net[]?.network == ($net | tonumber)) | .id' 2>/dev/null || true)
      for sid in $SERVER_IDS; do
        echo "Deleting Karpenter-provisioned Hetzner server $sid..."
        curl -sf -X DELETE -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers/$sid" >/dev/null || true
      done
    EOT
    , "\r", "")
  }
}

resource "null_resource" "karpenter_omni_destroy_cleanup" {
  count = var.omni_cluster_name != "" ? 1 : 0

  triggers = {
    network_id   = var.network_id
    hcloud_token = var.hcloud_token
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
      SERVER_IDS=$(curl -sf -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers?label_selector=karpenter.sh/nodeclaim,!managed-by" | jq -r --arg net "$NET_ID" '.servers[] | select(.private_net[]?.network == ($net | tonumber)) | .id' 2>/dev/null || true)
      for sid in $SERVER_IDS; do
        echo "Deleting Karpenter-provisioned Hetzner server $sid..."
        curl -sf -X DELETE -H "Authorization: Bearer $TOKEN" "https://api.hetzner.cloud/v1/servers/$sid" >/dev/null || true
      done
    EOT
    , "\r", "")
  }
}
