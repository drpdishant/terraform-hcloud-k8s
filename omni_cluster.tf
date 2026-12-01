# Declarative Talos cluster creation & machine onboarding via siderolabs/omni provider

data "tls_certificate" "omni" {
  count = (local.use_omni_provider || local.use_external_omni) && nonsensitive(var.omni_ca_cert == "") && var.omni_insecure_skip_tls_verify && var.omni_endpoint != "" ? 1 : 0

  url          = replace(local.omni_siderolink_base_url, "/^https?:\\/\\//", "tls://")
  verify_chain = false
}

resource "omni_join_token" "cluster" {
  count = local.use_omni_provider && var.omni_join_token == "" ? 1 : 0

  name = substr("${local.cluster_prefix}-join", 0, 16)
}

data "omni_machine_join_config" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  token_id        = var.omni_join_token != "" ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = {
    cluster = var.cluster_name
    role    = "controlplane"
    node    = "${local.cluster_prefix}-cp-${count.index + 1}"
  }
}

data "omni_machine_join_config" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  token_id        = var.omni_join_token != "" ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = merge(each.value.labels, {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-wk-${each.key}"
  })
}

resource "omni_machine_wait" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  labels = {
    cluster = var.cluster_name
    role    = "controlplane"
    node    = "${local.cluster_prefix}-cp-${count.index + 1}"
  }
  triggers = {
    server_id = hcloud_server.k8s_server[count.index].id
  }
  remove_on_destroy = true
}

resource "omni_machine_wait" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  labels = {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-wk-${each.key}"
  }
  triggers = {
    server_id = hcloud_server.k8s_worker[each.key].id
  }
  remove_on_destroy = true
}

resource "omni_cluster" "this" {
  count = local.use_omni_provider ? 1 : 0

  name               = var.cluster_name
  talos_version      = trimprefix(var.talos_version, "v")
  kubernetes_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")
}

resource "omni_config_patch" "network" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  name    = "hcloud-ccm"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    cluster = {
      externalCloudProvider = {
        enabled = true
      }
    }
  })
}

resource "omni_config_patch" "kubenode" {
  count = local.use_omni_provider ? 1 : 0

  name    = "hcloud-kubenode-ip"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeNodeConfig"
    nodeIP = {
      validSubnets = [var.subnetwork_cidr]
    }
  })
}

resource "omni_config_patch" "etcd" {
  count = local.use_omni_provider ? 1 : 0

  name    = "hcloud-etcd-subnet"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.controlplane[0].id
  }
  data = yamlencode({
    cluster = {
      etcd = {
        advertisedSubnets = [var.subnetwork_cidr]
      }
    }
  })
}

resource "omni_config_patch" "cp_nat" {
  count = local.use_omni_provider && var.enable_nat_gateway && var.nat_gateway_mode == "control_plane" ? 1 : 0

  name    = "hcloud-cp-nat-forward"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.controlplane[0].id
  }
  data = yamlencode({
    machine = {
      sysctls = {
        "net.ipv4.ip_forward" = "1"
      }
    }
  })
}

resource "omni_machine_set" "controlplane" {
  count = local.use_omni_provider ? 1 : 0

  cluster = omni_cluster.this[0].name
  role    = "controlplane"
}

resource "omni_machine_set_node" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  cluster     = omni_cluster.this[0].name
  machine_set = omni_machine_set.controlplane[0].id
  machine_id  = omni_machine_wait.cp[count.index].machine_id
}

resource "omni_machine_set" "workers" {
  count = local.use_omni_provider && length(local.worker_nodes) > 0 ? 1 : 0

  cluster = omni_cluster.this[0].name
  role    = "workers"
}

resource "omni_machine_set_node" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  cluster     = omni_cluster.this[0].name
  machine_set = omni_machine_set.workers[0].id
  machine_id  = omni_machine_wait.worker[each.key].machine_id
}

resource "omni_cluster_wait" "this" {
  count = local.use_omni_provider ? 1 : 0

  cluster     = omni_cluster.this[0].name
  machine_ids = concat(omni_machine_wait.cp[*].machine_id, [for w in omni_machine_wait.worker : w.machine_id])

  depends_on = [
    omni_machine_set_node.cp,
    omni_machine_set_node.worker,
    omni_config_patch.network,
    omni_config_patch.kubenode,
    omni_config_patch.etcd,
    omni_config_patch.cp_nat
  ]
}

resource "null_resource" "omni_hcloud_addons" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  triggers = {
    cluster_name      = omni_cluster.this[0].name
    hcloud_network_id = tostring(hcloud_network.k8s_net.id)
    hcloud_token      = var.hcloud_token
    omni_endpoint     = local.omni_provider_endpoint
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      OMNI_CLUSTER_NAME = omni_cluster.this[0].name
      OMNI_ENDPOINT     = local.omni_provider_endpoint
      OMNI_SA_KEY       = var.omni_service_account_key
      OMNI_INSECURE     = var.omni_insecure_skip_tls_verify ? "true" : "false"
      HCLOUD_TOKEN_VAL  = var.hcloud_token
      HCLOUD_NETWORK_ID = tostring(hcloud_network.k8s_net.id)
      NET_GATEWAY_IP    = cidrhost(var.network_cidr, 1)
    }
    command = <<-EOT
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
      if ! command -v omnictl >/dev/null 2>&1; then
        curl -sfL "https://github.com/siderolabs/omni/releases/download/v1.13.3/omnictl-linux-$${ARCH}" -o "$TMP_DIR/omnictl"
        chmod +x "$TMP_DIR/omnictl"
      fi

      OMNI_TLS_FLAG=""
      if [ "$OMNI_INSECURE" = "true" ]; then
        OMNI_TLS_FLAG="--insecure-skip-tls-verify"
      fi

      KC="$TMP_DIR/kubeconfig"
      export OMNI_ENDPOINT OMNI_SERVICE_ACCOUNT_KEY="$OMNI_SA_KEY"
      omnictl $OMNI_TLS_FLAG kubeconfig -c "$OMNI_CLUSTER_NAME" --service-account --user terraform-addons --ttl 1h -m=false --force "$KC"
      if [ "$OMNI_INSECURE" = "true" ]; then
        CLUSTER_CTX=$(kubectl --kubeconfig="$KC" config view --minify -o jsonpath='{.clusters[0].name}')
        kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority-data" >/dev/null 2>&1 || true
        kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority" >/dev/null 2>&1 || true
        kubectl --kubeconfig="$KC" config set-cluster "$CLUSTER_CTX" --insecure-skip-tls-verify=true >/dev/null
      fi
      chmod 600 "$KC"
      export KUBECONFIG="$KC"

      if kubectl -n kube-system get ds kube-flannel >/dev/null 2>&1; then
        if ! kubectl -n kube-system get ds kube-flannel -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -q "iface-can-reach"; then
          kubectl -n kube-system patch ds kube-flannel --type=json \
            -p="[{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"--iface-can-reach=$NET_GATEWAY_IP\"}]"
          kubectl -n kube-system rollout status ds/kube-flannel --timeout=120s
        fi
      fi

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
    EOT
  }

  depends_on = [omni_cluster_wait.this]
}

locals {
  enable_omni_karpenter = local.use_omni_provider && var.enable_worker_autoscaler && var.worker_autoscaler_provider == "karpenter" && length(var.worker_groups) > 0

  omni_worker_nat_route_doc = var.enable_nat_gateway ? join("\n---\n", [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "DHCPv4Config"
      name       = "eth0"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "LinkConfig"
      name       = "eth0"
      up         = true
      routes = [
        {
          destination = "${cidrhost(var.network_cidr, 1)}/32"
        },
        {
          gateway = cidrhost(var.network_cidr, 1)
        }
      ]
    })
  ]) : ""

  omni_karpenter_user_data = {
    for group_name, _ in var.worker_groups : group_name => join("\n---\n", compact([
      try(data.omni_machine_join_config.karpenter[group_name].config, ""),
      local.omni_trusted_roots_doc,
      local.omni_worker_nat_route_doc
    ]))
  }
}

data "omni_machine_join_config" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  token_id        = nonsensitive(var.omni_join_token != "") ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = merge(each.value.labels, {
    cluster          = var.cluster_name
    role             = "worker"
    "karpenter-pool" = "${local.cluster_prefix}-${each.key}"
  })
}

resource "omni_machine_class" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  name = substr("${local.cluster_prefix}-${each.key}", 0, 63)
  match_labels = [
    "karpenter-pool = ${local.cluster_prefix}-${each.key}"
  ]
}

resource "omni_machine_set" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  cluster = omni_cluster.this[0].name
  name    = "karpenter-${each.key}"
  role    = "workers"

  machine_class = {
    name            = omni_machine_class.karpenter[each.key].name
    allocation_type = "Unlimited"
  }

  depends_on = [
    omni_machine_set_node.cp,
    omni_machine_set_node.worker
  ]
}

resource "omni_config_patch" "karpenter_nat_route" {
  for_each = local.enable_omni_karpenter && var.enable_nat_gateway ? var.worker_groups : {}

  name    = "karpenter-${each.key}-nat-route"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.karpenter[each.key].id
  }
  data = local.omni_worker_nat_route_doc
}

resource "null_resource" "omni_karpenter_gc" {
  count = local.enable_omni_karpenter ? 1 : 0

  triggers = {
    cluster_name     = omni_cluster.this[0].name
    omni_endpoint    = local.omni_provider_endpoint
    omni_sa_key_sha  = sha256(var.omni_service_account_key)
    omni_insecure    = var.omni_insecure_skip_tls_verify ? "true" : "false"
    omni_cluster_sha = filesha256("${path.module}/omni_cluster.tf")
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      OMNI_CLUSTER_NAME = omni_cluster.this[0].name
      OMNI_ENDPOINT     = local.omni_provider_endpoint
      OMNI_SA_KEY       = var.omni_service_account_key
      OMNI_INSECURE     = var.omni_insecure_skip_tls_verify ? "true" : "false"
    }
    command = <<-EOT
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
      if ! command -v omnictl >/dev/null 2>&1; then
        curl -sfL "https://github.com/siderolabs/omni/releases/download/v1.13.3/omnictl-linux-$${ARCH}" -o "$TMP_DIR/omnictl"
        chmod +x "$TMP_DIR/omnictl"
      fi

      OMNI_TLS_FLAG=""
      if [ "$OMNI_INSECURE" = "true" ]; then
        OMNI_TLS_FLAG="--insecure-skip-tls-verify"
      fi

      KC="$TMP_DIR/kubeconfig"
      export OMNI_ENDPOINT OMNI_SERVICE_ACCOUNT_KEY="$OMNI_SA_KEY"
      omnictl $OMNI_TLS_FLAG kubeconfig -c "$OMNI_CLUSTER_NAME" --service-account --user terraform-gc --ttl 1h -m=false --force "$KC"
      if [ "$OMNI_INSECURE" = "true" ]; then
        CLUSTER_CTX=$(kubectl --kubeconfig="$KC" config view --minify -o jsonpath='{.clusters[0].name}')
        kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority-data" >/dev/null 2>&1 || true
        kubectl --kubeconfig="$KC" config unset "clusters.$${CLUSTER_CTX}.certificate-authority" >/dev/null 2>&1 || true
        kubectl --kubeconfig="$KC" config set-cluster "$CLUSTER_CTX" --insecure-skip-tls-verify=true >/dev/null
      fi
      chmod 600 "$KC"
      export KUBECONFIG="$KC"

      kubectl -n kube-system create secret generic omni-karpenter-gc \
        --from-literal="OMNI_ENDPOINT=$OMNI_ENDPOINT" \
        --from-literal="OMNI_SERVICE_ACCOUNT_KEY=$OMNI_SA_KEY" \
        --dry-run=client -o yaml | kubectl apply -f -

      cat <<YAML | kubectl apply -f -
apiVersion: v1
kind: ServiceAccount
metadata:
  name: omni-karpenter-gc
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: omni-karpenter-gc
rules:
  - apiGroups: ["karpenter.sh"]
    resources: ["nodeclaims"]
    verbs: ["get", "list"]
  - apiGroups: [""]
    resources: ["nodes"]
    verbs: ["get", "list"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: omni-karpenter-gc
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: omni-karpenter-gc
subjects:
  - kind: ServiceAccount
    name: omni-karpenter-gc
    namespace: kube-system
---
apiVersion: batch/v1
kind: CronJob
metadata:
  name: omni-karpenter-gc
  namespace: kube-system
spec:
  schedule: "*/1 * * * *"
  concurrencyPolicy: Forbid
  successfulJobsHistoryLimit: 1
  failedJobsHistoryLimit: 2
  jobTemplate:
    spec:
      template:
        spec:
          serviceAccountName: omni-karpenter-gc
          restartPolicy: OnFailure
          hostNetwork: true
          dnsPolicy: ClusterFirstWithHostNet
          nodeSelector:
            node-role.kubernetes.io/control-plane: ""
          tolerations:
            - key: node-role.kubernetes.io/control-plane
              effect: NoSchedule
          containers:
            - name: gc
              image: alpine:3.21
              envFrom:
                - secretRef:
                    name: omni-karpenter-gc
              env:
                - name: CLUSTER_NAME
                  value: "$OMNI_CLUSTER_NAME"
                - name: OMNI_INSECURE
                  value: "$OMNI_INSECURE"
              command:
                - /bin/sh
                - -ec
                - |
                  apk add --no-cache curl jq >/dev/null
                  ARCH=\$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
                  curl -sfL "https://github.com/siderolabs/omni/releases/download/v1.13.3/omnictl-linux-\$ARCH" -o /tmp/omnictl
                  chmod +x /tmp/omnictl

                  TLS_FLAG=""
                  if [ "\$OMNI_INSECURE" = "true" ]; then
                    TLS_FLAG="--insecure-skip-tls-verify"
                  fi

                  TOKEN=\$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
                  NODES_JSON=\$(curl -sfk -H "Authorization: Bearer \$TOKEN" \
                    "https://\$${KUBERNETES_SERVICE_HOST}:\$${KUBERNETES_SERVICE_PORT}/api/v1/nodes")
                  CLAIMS_JSON=\$(curl -sfk -H "Authorization: Bearer \$TOKEN" \
                    "https://\$${KUBERNETES_SERVICE_HOST}:\$${KUBERNETES_SERVICE_PORT}/apis/karpenter.sh/v1/nodeclaims")

                  echo "\$NODES_JSON" | jq -e '.items | type == "array"' >/dev/null
                  echo "\$CLAIMS_JSON" | jq -e '.items | type == "array"' >/dev/null

                  ACTIVE_IDS=\$(printf '%s\n%s\n' "\$NODES_JSON" "\$CLAIMS_JSON" | jq -rs '
                    [
                      (.[0].items[] | (.metadata.name, (.spec.providerID // empty), (.status.addresses[]?.address // empty))),
                      (.[1].items[] | (.metadata.name, (.status.nodeName // empty), (.status.providerID // empty)))
                    ]
                    | map(select(. != ""))
                    | unique
                    | join(" ")
                  ')

                  /tmp/omnictl \$TLS_FLAG get machinestatus -l "omni.sidero.dev/cluster=\$CLUSTER_NAME" -o json \
                    | jq -c 'select(.metadata.labels["karpenter-pool"] != null)' \
                    | while read -r line; do
                        ID=\$(echo "\$line" | jq -r '.metadata.id')
                        HOST=\$(echo "\$line" | jq -r '.spec.network.hostname // ""')
                        PLATFORM_HOST=\$(echo "\$line" | jq -r '.spec.platformmetadata.hostname // ""')
                        PROVIDER_ID=\$(echo "\$line" | jq -r '.spec.platformmetadata.providerid // ""')
                        IPS=\$(echo "\$line" | jq -r '[.spec.network.addresses[]? | split("/")[0]] | join(" ")')
                        CONNECTED=\$(echo "\$line" | jq -r '.spec.connected // false')

                        IN_CLUSTER=false
                        for candidate in \$PROVIDER_ID \$HOST \$PLATFORM_HOST \$IPS; do
                          [ -z "\$candidate" ] && continue
                          for active in \$ACTIVE_IDS; do
                            if [ "\$candidate" = "\$active" ]; then
                              IN_CLUSTER=true
                              break 2
                            fi
                          done
                        done

                        if [ "\$IN_CLUSTER" = "true" ]; then
                          continue
                        fi

                        if [ "\$CONNECTED" = "false" ] || [ -n "\$PROVIDER_ID" ] || [ -n "\$HOST" ]; then
                          echo "Cleaning up stale Karpenter machine \$ID (host=\$HOST platform_host=\$PLATFORM_HOST provider_id=\$PROVIDER_ID connected=\$CONNECTED)"
                          /tmp/omnictl \$TLS_FLAG cluster machine delete "\$ID" --force --timeout 30s || true
                          /tmp/omnictl \$TLS_FLAG delete link "\$ID" || true
                          /tmp/omnictl \$TLS_FLAG delete machine "\$ID" || true
                        fi
                      done
YAML
    EOT
  }

  depends_on = [
    omni_cluster_wait.this,
    omni_machine_set.karpenter
  ]
}
