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

locals {
  enable_omni_robot        = local.use_omni_provider && var.enable_robot_workers && length(var.robot_servers) > 0
  omni_robot_use_vswitch   = var.robot_use_vswitch && alltrue([for _, s in var.robot_servers : s.private_ip != ""])
  omni_robot_schematic_id  = var.robot_talos_schematic_id != "" ? var.robot_talos_schematic_id : var.talos_schematic_id
  omni_talos_version_parts = split(".", regex("^[0-9]+\\.[0-9]+", trimprefix(var.talos_version, "v")))
  omni_use_kubelet_config  = tonumber(local.omni_talos_version_parts[0]) > 1 || (tonumber(local.omni_talos_version_parts[0]) == 1 && tonumber(local.omni_talos_version_parts[1]) >= 14)

  # HCCM's node controllers delete any Node they cannot match to a Hetzner Cloud server.
  # With Robot credentials HCCM adopts the Robot worker via its provider ID; without them
  # we disable the node controllers so the Robot worker's Node is not deleted.
  hcloud_ccm_robot_enabled = local.enable_omni_robot && var.robot_username != "" && var.robot_password != ""
  hcloud_ccm_helm_args = var.hcloud_ccm_args != null ? var.hcloud_ccm_args : (
    local.enable_omni_robot && !local.hcloud_ccm_robot_enabled ? { controllers = "*,-cloud-node,-cloud-node-lifecycle" } : {}
  )
}

data "omni_machine_join_config" "robot" {
  for_each = local.enable_omni_robot ? var.robot_servers : {}

  token_id        = var.omni_join_token != "" ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = merge(each.value.labels, {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-robot-${each.key}"
    robot   = each.key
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

resource "omni_machine_wait" "robot" {
  for_each = local.enable_omni_robot ? var.robot_servers : {}

  labels = {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-robot-${each.key}"
  }
  triggers = {
    server_number = tostring(each.value.server_number)
    public_ip     = each.value.public_ip
  }
  remove_on_destroy = true

  depends_on = [module.robot_worker]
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

resource "omni_config_patch" "kubespan" {
  count = local.use_omni_provider && var.enable_kubespan ? 1 : 0

  name    = "hcloud-kubespan"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    machine = {
      network = {
        kubespan = {
          enabled                     = true
          mtu                         = var.kubespan_mtu
          advertiseKubernetesNetworks = var.kubespan_advertise_kubernetes_networks
        }
      }
    }
  })
}

resource "omni_config_patch" "cilium_cni" {
  count = local.use_omni_provider && var.omni_talos_cni == "cilium" ? 1 : 0

  name    = "hcloud-cilium-cni"
  cluster = omni_cluster.this[0].name
  data = join("\n---\n", [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      "$patch"   = "delete"
    }),
  ])
}

resource "omni_config_patch" "node_tuning" {
  count = local.use_omni_provider ? 1 : 0

  name    = "hcloud-node-tuning"
  cluster = omni_cluster.this[0].name
  data = join("\n---\n", [
    yamlencode({
      machine = {
        time = {
          servers = [
            "ntp1.hetzner.de",
            "ntp2.hetzner.com",
            "ntp3.hetzner.net",
            "time.cloudflare.com"
          ]
        }
        sysctls = {
          "net.core.somaxconn"          = "65535"
          "net.core.netdev_max_backlog" = "4096"
        }
      }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "ResolverConfig"
      hostDNS = {
        enabled              = true
        forwardKubeDNSToHost = true
        resolveMemberNames   = true
      }
    }),
  ])
}

resource "omni_config_patch" "kube_audit" {
  count = local.use_omni_provider && var.enable_talos_kube_audit ? 1 : 0

  name    = "hcloud-kube-audit"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.controlplane[0].id
  }
  data = yamlencode({
    cluster = {
      apiServer = {
        auditPolicy = {
          apiVersion = "audit.k8s.io/v1"
          kind       = "Policy"
          omitStages = ["RequestReceived"]
          rules = [
            {
              level = "None"
              verbs = ["get", "list", "watch"]
            },
            {
              level = "None"
              resources = [
                { group = "coordination.k8s.io", resources = ["leases"] },
                { group = "", resources = ["events"] },
              ]
            },
            {
              level = "Metadata"
              resources = [
                { group = "", resources = ["secrets", "configmaps", "serviceaccounts/token"] },
                { group = "authentication.k8s.io", resources = ["tokenreviews"] },
              ]
            },
            {
              level = "RequestResponse"
              verbs = ["create", "update", "patch", "delete"]
              resources = [
                { group = "", resources = ["pods", "pods/exec", "pods/portforward", "pods/attach", "serviceaccounts"] },
                { group = "apps", resources = ["deployments", "daemonsets", "statefulsets"] },
                { group = "rbac.authorization.k8s.io", resources = ["roles", "rolebindings", "clusterroles", "clusterrolebindings"] },
                { group = "apiextensions.k8s.io", resources = ["customresourcedefinitions"] },
                { group = "admissionregistration.k8s.io", resources = ["validatingwebhookconfigurations", "mutatingwebhookconfigurations"] },
              ]
            },
            {
              level = "Metadata"
              verbs = ["create", "update", "patch", "delete", "deletecollection"]
            },
          ]
        }
      }
    }
  })
}

resource "omni_config_patch" "talos_logging" {
  count = local.use_omni_provider && length(var.talos_logging_destinations) > 0 ? 1 : 0

  name    = "hcloud-talos-logging"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    machine = {
      logging = {
        destinations = [
          for d in var.talos_logging_destinations : {
            endpoint = d.endpoint
            format   = d.format
          }
        ]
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

resource "omni_machine_set" "robot" {
  for_each = local.enable_omni_robot ? var.robot_servers : {}

  cluster = omni_cluster.this[0].name
  name    = "robot-${each.key}"
  role    = "workers"
}

resource "omni_machine_set_node" "robot" {
  for_each = local.enable_omni_robot ? var.robot_servers : {}

  cluster     = omni_cluster.this[0].name
  machine_set = omni_machine_set.robot[each.key].id
  machine_id  = omni_machine_wait.robot[each.key].machine_id
}

resource "omni_config_patch" "robot" {
  for_each = local.enable_omni_robot ? var.robot_servers : {}

  name    = "robot-${each.key}-config"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.robot[each.key].id
  }
  data = join("\n---\n", compact(concat([
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "HostnameConfig"
      auto       = "off"
      hostname   = "${local.cluster_prefix}-robot-${each.key}"
    }),
    yamlencode(merge(
      {
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"
        nodeIP = {
          validSubnets = [local.omni_robot_use_vswitch ? var.robot_vswitch_subnet_cidr : "${each.value.public_ip}/32"]
        }
      },
      # hcloud-csi's node DaemonSet already excludes `instance.hetzner.cloud/provided-by=robot`.
      # Set it here so Robot workers never attract the Cloud CSI node plugin.
      {
        labels = merge(each.value.labels, {
          "hcloud/node-group"                  = "robot-${each.key}"
          "instance.hetzner.cloud/provided-by" = "robot"
        })
      },
      length(each.value.taints) > 0 ? {
        taints = {
          for t in each.value.taints :
          (strcontains(t, "=") ? split("=", t)[0] : split(":", t)[0]) =>
          (strcontains(t, "=") ? join("=", slice(split("=", t), 1, length(split("=", t)))) : split(":", t)[1])
        }
      } : {}
    )),
    each.value.server_number > 0 && local.omni_use_kubelet_config ? yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      extraArgs = {
        "provider-id" = "hrobot://${tostring(each.value.server_number)}"
      }
    }) : "",
    ((each.value.server_number > 0 && !local.omni_use_kubelet_config) || local.omni_robot_use_vswitch || try(each.value.labels["accelerator"], "") == "nvidia") ? yamlencode({
      machine = merge(
        each.value.server_number > 0 && !local.omni_use_kubelet_config ? {
          kubelet = {
            extraArgs = {
              "provider-id" = "hrobot://${tostring(each.value.server_number)}"
            }
          }
        } : {},
        local.omni_robot_use_vswitch ? {
          network = {
            interfaces = [
              {
                interface = each.value.interface
                dhcp      = true
                vlans = [
                  {
                    vlanId    = var.robot_vswitch_vlan
                    mtu       = 1400
                    addresses = [strcontains(each.value.private_ip, "/") ? each.value.private_ip : "${each.value.private_ip}/24"]
                    routes = [
                      {
                        network = var.network_cidr
                        gateway = cidrhost(var.robot_vswitch_subnet_cidr, 1)
                      }
                    ]
                  }
                ]
              }
            ]
          }
        } : {},
        try(each.value.labels["accelerator"], "") == "nvidia" ? {
          kernel = {
            modules = [
              { name = "nvidia" },
              { name = "nvidia_uvm" },
              { name = "nvidia_drm" },
              { name = "nvidia_modeset" },
            ]
          }
        } : {}
      )
    }) : "",
  ], try(module.robot_worker[0].storage_config_docs[each.key], []))))
}

resource "omni_cluster_wait" "this" {
  count = local.use_omni_provider ? 1 : 0

  cluster = omni_cluster.this[0].name
  machine_ids = local.enable_omni_karpenter ? null : concat(
    omni_machine_wait.cp[*].machine_id,
    [for w in omni_machine_wait.worker : w.machine_id],
    [for r in omni_machine_wait.robot : r.machine_id],
  )
  triggers = local.enable_omni_karpenter ? {
    static_machine_ids = join(",", sort(concat(
      omni_machine_wait.cp[*].machine_id,
      [for w in omni_machine_wait.worker : w.machine_id],
      [for r in omni_machine_wait.robot : r.machine_id],
    )))
  } : null

  depends_on = [
    omni_machine_set_node.cp,
    omni_machine_set_node.worker,
    omni_machine_set_node.robot,
    omni_config_patch.network,
    omni_config_patch.kubenode,
    omni_config_patch.etcd,
    omni_config_patch.cp_nat,
    omni_config_patch.kubespan,
    omni_config_patch.cilium_cni,
    omni_config_patch.node_tuning,
    omni_config_patch.kube_audit,
    omni_config_patch.talos_logging,
    omni_config_patch.robot,
    omni_config_patch.worker_ephemeral_encryption,
    omni_config_patch.worker_user_volume,
  ]
}

data "helm_template" "omni_cilium" {
  count = local.use_omni_provider && var.omni_talos_cni == "cilium" ? 1 : 0

  name         = "cilium"
  repository   = "https://helm.cilium.io/"
  chart        = "cilium"
  version      = var.cilium_version
  namespace    = "kube-system"
  kube_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")

  values = [yamlencode({
    ipam = {
      mode = "kubernetes"
    }
    operator = {
      replicas = var.server_count >= 2 ? 2 : 1
    }
    kubeProxyReplacement = true
    cgroup = {
      autoMount = {
        enabled = false
      }
      hostRoot = "/sys/fs/cgroup"
    }
    securityContext = {
      capabilities = {
        ciliumAgent      = ["CHOWN", "KILL", "NET_ADMIN", "NET_RAW", "IPC_LOCK", "SYS_ADMIN", "SYS_RESOURCE", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"]
        cleanCiliumState = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
      }
    }
    k8sServiceHost = "127.0.0.1"
    k8sServicePort = 7445
  })]
}

resource "omni_kubernetes_manifest" "cilium" {
  count = local.use_omni_provider && var.omni_talos_cni == "cilium" ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "cilium"
  weight  = 50
  mode    = "full"
  data    = sensitive(data.helm_template.omni_cilium[0].manifest)

  depends_on = [
    omni_cluster.this,
    omni_config_patch.cilium_cni,
  ]
}

data "helm_template" "omni_hcloud_ccm" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  name         = "hcloud-cloud-controller-manager"
  repository   = "https://charts.hetzner.cloud"
  chart        = "hcloud-cloud-controller-manager"
  namespace    = "kube-system"
  kube_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")
  values       = [yamlencode({ args = local.hcloud_ccm_helm_args })]

  set {
    name  = "networking.enabled"
    value = "true"
  }

  set {
    name  = "env.HCLOUD_NETWORK_ROUTES_ENABLED.value"
    value = "false"
    type  = "string"
  }

  set {
    name  = "robot.enabled"
    value = local.hcloud_ccm_robot_enabled ? "true" : "false"
    type  = "string"
  }
}

data "helm_template" "omni_hcloud_csi" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  name         = "hcloud-csi"
  repository   = "https://charts.hetzner.cloud"
  chart        = "hcloud-csi"
  namespace    = "kube-system"
  kube_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")

  set {
    name  = "controller.tolerations[0].key"
    value = "node-role.kubernetes.io/control-plane"
  }

  set {
    name  = "controller.tolerations[0].operator"
    value = "Exists"
  }

  set {
    name  = "controller.tolerations[0].effect"
    value = "NoSchedule"
  }
}

resource "omni_kubernetes_manifest" "hcloud_ccm" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "hcloud-ccm"
  weight  = 100
  mode    = "full"
  data = sensitive(join("\n---\n", [
    yamlencode({
      apiVersion = "v1"
      kind       = "Secret"
      metadata = {
        name      = "hcloud"
        namespace = "kube-system"
      }
      type = "Opaque"
      stringData = merge(
        {
          token   = var.hcloud_token
          network = tostring(hcloud_network.k8s_net.id)
        },
        local.hcloud_ccm_robot_enabled ? {
          "robot-user"     = var.robot_username
          "robot-password" = var.robot_password
        } : {}
      )
    }),
    data.helm_template.omni_hcloud_ccm[0].manifest,
  ]))

  depends_on = [
    omni_cluster.this,
    omni_kubernetes_manifest.cilium,
  ]
}

resource "omni_kubernetes_manifest" "hcloud_csi" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "hcloud-csi"
  weight  = 200
  mode    = "full"
  data    = sensitive(data.helm_template.omni_hcloud_csi[0].manifest)

  depends_on = [omni_kubernetes_manifest.hcloud_ccm]
}

resource "omni_kubernetes_manifest" "hcloud_csi_encryption" {
  count = local.use_omni_provider && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "hcloud-csi-encryption"
  weight  = 210
  mode    = "full"
  data    = sensitive(local.hcloud_csi_encryption_manifest)

  depends_on = [omni_kubernetes_manifest.hcloud_csi]
}

resource "null_resource" "omni_flannel_patch" {
  count = local.use_omni_provider && var.enable_hcloud_ccm && var.omni_talos_cni == "flannel" ? 1 : 0

  triggers = {
    cluster_name   = omni_cluster.this[0].name
    net_gateway_ip = cidrhost(var.network_cidr, 1)
    omni_endpoint  = local.omni_provider_endpoint
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      OMNI_CLUSTER_NAME = omni_cluster.this[0].name
      OMNI_ENDPOINT     = local.omni_provider_endpoint
      OMNI_SA_KEY       = var.omni_service_account_key
      OMNI_INSECURE     = var.omni_insecure_skip_tls_verify ? "true" : "false"
      NET_GATEWAY_IP    = cidrhost(var.network_cidr, 1)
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
    EOT
    , "\r", "")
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

  omni_ephemeral_machine_sets = local.use_omni_provider && var.enable_talos_worker_ephemeral_encryption && !var.enable_talos_disk_encryption ? merge(
    length(local.worker_nodes) > 0 ? {
      workers = omni_machine_set.workers[0].id
    } : {},
    local.enable_omni_karpenter ? {
      for group_name, _ in var.worker_groups :
      "karpenter-${group_name}" => omni_machine_set.karpenter[group_name].id
    } : {}
  ) : {}
}

resource "omni_config_patch" "worker_ephemeral_encryption" {
  for_each = local.omni_ephemeral_machine_sets

  name    = "${each.key}-ephemeral-encryption"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = each.value
  }
  data = module.worker.ephemeral_volume_config_doc
}

resource "omni_config_patch" "worker_user_volume" {
  for_each = local.use_omni_provider ? { for k, w in local.worker_nodes : k => w if w.volume_size > 0 } : {}

  name    = "worker-${each.key}-user-volume"
  cluster = omni_cluster.this[0].name
  selector = {
    cluster_machine = omni_machine_wait.worker[each.key].machine_id
  }
  data = module.worker.worker_volume_config_docs[each.key]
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

data "helm_template" "omni_karpenter" {
  count = local.enable_omni_karpenter ? 1 : 0

  name         = "karpenter-provider-hetzner"
  repository   = "oci://ghcr.io/stubbi/charts"
  chart        = "karpenter-provider-hetzner"
  version      = module.karpenter_worker[0].helm_chart_version
  namespace    = "kube-system"
  kube_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")
  include_crds = true
  values       = [module.karpenter_worker[0].helm_values_yaml]
}

locals {
  omni_karpenter_patched_yaml = local.enable_omni_karpenter ? join("\n---\n", [
    for doc in [
      for raw in split("\n---\n", data.helm_template.omni_karpenter[0].manifest) :
      try(yamldecode(raw), null)
      ] : (
      try(doc.kind, "") == "Deployment" && try(doc.metadata.name, "") == "karpenter-provider-hetzner" ? yamlencode(merge(doc, {
        spec = merge(doc.spec, {
          template = merge(doc.spec.template, {
            spec = merge(doc.spec.template.spec, {
              hostNetwork = true
              dnsPolicy   = "Default"
            })
          })
        })
      })) : yamlencode(doc)
    )
    if doc != null
  ]) : ""

  omni_karpenter_gc_script = <<-SH
    apk add --no-cache curl jq >/dev/null
    ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
    curl -sfL "https://github.com/siderolabs/omni/releases/download/v1.13.3/omnictl-linux-$ARCH" -o /tmp/omnictl
    chmod +x /tmp/omnictl

    TLS_FLAG=""
    if [ "$OMNI_INSECURE" = "true" ]; then
      TLS_FLAG="--insecure-skip-tls-verify"
    fi

    TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
    NODES_JSON=$(curl -sfk -H "Authorization: Bearer $TOKEN" \
      "https://$${KUBERNETES_SERVICE_HOST}:$${KUBERNETES_SERVICE_PORT}/api/v1/nodes")
    CLAIMS_JSON=$(curl -sfk -H "Authorization: Bearer $TOKEN" \
      "https://$${KUBERNETES_SERVICE_HOST}:$${KUBERNETES_SERVICE_PORT}/apis/karpenter.sh/v1/nodeclaims")

    echo "$NODES_JSON" | jq -e '.items | type == "array"' >/dev/null
    echo "$CLAIMS_JSON" | jq -e '.items | type == "array"' >/dev/null

    ACTIVE_IDS=$(printf '%s\n%s\n' "$NODES_JSON" "$CLAIMS_JSON" | jq -rs '
      [
        (.[0].items[] | (.metadata.name, (.spec.providerID // empty), (.status.addresses[]?.address // empty))),
        (.[1].items[] | (.metadata.name, (.status.nodeName // empty), (.status.providerID // empty)))
      ]
      | map(select(. != ""))
      | unique
      | join(" ")
    ')

    /tmp/omnictl $TLS_FLAG get machinestatus -l "omni.sidero.dev/cluster=$CLUSTER_NAME" -o json \
      | jq -c 'select(.metadata.labels["karpenter-pool"] != null)' \
      | while read -r line; do
          ID=$(echo "$line" | jq -r '.metadata.id')
          HOST=$(echo "$line" | jq -r '.spec.network.hostname // ""')
          PLATFORM_HOST=$(echo "$line" | jq -r '.spec.platformmetadata.hostname // ""')
          PROVIDER_ID=$(echo "$line" | jq -r '.spec.platformmetadata.providerid // ""')
          IPS=$(echo "$line" | jq -r '[.spec.network.addresses[]? | split("/")[0]] | join(" ")')
          CONNECTED=$(echo "$line" | jq -r '.spec.connected // false')

          IN_CLUSTER=false
          for candidate in $PROVIDER_ID $HOST $PLATFORM_HOST $IPS; do
            [ -z "$candidate" ] && continue
            for active in $ACTIVE_IDS; do
              if [ "$candidate" = "$active" ]; then
                IN_CLUSTER=true
                break 2
              fi
            done
          done

          if [ "$IN_CLUSTER" = "true" ]; then
            continue
          fi

          if [ "$CONNECTED" = "false" ] || [ -n "$PROVIDER_ID" ] || [ -n "$HOST" ]; then
            echo "Cleaning up stale Karpenter machine $ID (host=$HOST platform_host=$PLATFORM_HOST provider_id=$PROVIDER_ID connected=$CONNECTED)"
            /tmp/omnictl $TLS_FLAG cluster machine delete "$ID" --force --timeout 30s || true
            /tmp/omnictl $TLS_FLAG delete link "$ID" || true
            /tmp/omnictl $TLS_FLAG delete machine "$ID" || true
          fi
        done
  SH
}

resource "omni_kubernetes_manifest" "karpenter" {
  count = local.enable_omni_karpenter ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "karpenter"
  weight  = 300
  mode    = "full"
  data = sensitive(join("\n---\n", [
    module.karpenter_worker[0].secrets_yaml,
    local.omni_karpenter_patched_yaml,
  ]))

  depends_on = [
    omni_kubernetes_manifest.hcloud_ccm,
    omni_kubernetes_manifest.hcloud_csi,
    omni_machine_class.karpenter,
    omni_machine_set.karpenter,
  ]
}

resource "omni_kubernetes_manifest" "karpenter_pools" {
  count = local.enable_omni_karpenter ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "karpenter-pools"
  weight  = 350
  mode    = "full"
  data    = sensitive(module.karpenter_worker[0].node_classes_and_pools_yaml)

  depends_on = [omni_kubernetes_manifest.karpenter]
}

resource "omni_kubernetes_manifest" "omni_karpenter_gc" {
  count = local.enable_omni_karpenter ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "omni-karpenter-gc"
  weight  = 400
  mode    = "full"
  data = join("\n---\n", [
    yamlencode({
      apiVersion = "v1"
      kind       = "Secret"
      metadata = {
        name      = "omni-karpenter-gc"
        namespace = "kube-system"
      }
      type = "Opaque"
      stringData = {
        OMNI_ENDPOINT            = local.omni_provider_endpoint
        OMNI_SERVICE_ACCOUNT_KEY = var.omni_service_account_key
      }
    }),
    yamlencode({
      apiVersion = "v1"
      kind       = "ServiceAccount"
      metadata = {
        name      = "omni-karpenter-gc"
        namespace = "kube-system"
      }
    }),
    yamlencode({
      apiVersion = "rbac.authorization.k8s.io/v1"
      kind       = "ClusterRole"
      metadata = {
        name = "omni-karpenter-gc"
      }
      rules = [
        {
          apiGroups = ["karpenter.sh"]
          resources = ["nodeclaims"]
          verbs     = ["get", "list"]
        },
        {
          apiGroups = [""]
          resources = ["nodes"]
          verbs     = ["get", "list"]
        }
      ]
    }),
    yamlencode({
      apiVersion = "rbac.authorization.k8s.io/v1"
      kind       = "ClusterRoleBinding"
      metadata = {
        name = "omni-karpenter-gc"
      }
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io"
        kind     = "ClusterRole"
        name     = "omni-karpenter-gc"
      }
      subjects = [
        {
          kind      = "ServiceAccount"
          name      = "omni-karpenter-gc"
          namespace = "kube-system"
        }
      ]
    }),
    yamlencode({
      apiVersion = "batch/v1"
      kind       = "CronJob"
      metadata = {
        name      = "omni-karpenter-gc"
        namespace = "kube-system"
      }
      spec = {
        schedule                   = "*/1 * * * *"
        concurrencyPolicy          = "Forbid"
        successfulJobsHistoryLimit = 1
        failedJobsHistoryLimit     = 2
        jobTemplate = {
          spec = {
            template = {
              spec = {
                serviceAccountName = "omni-karpenter-gc"
                restartPolicy      = "OnFailure"
                hostNetwork        = true
                dnsPolicy          = "ClusterFirstWithHostNet"
                nodeSelector = {
                  "node-role.kubernetes.io/control-plane" = ""
                }
                tolerations = [
                  {
                    key    = "node-role.kubernetes.io/control-plane"
                    effect = "NoSchedule"
                  }
                ]
                containers = [
                  {
                    name  = "gc"
                    image = "alpine:3.21"
                    envFrom = [
                      {
                        secretRef = {
                          name = "omni-karpenter-gc"
                        }
                      }
                    ]
                    env = [
                      {
                        name  = "CLUSTER_NAME"
                        value = omni_cluster.this[0].name
                      },
                      {
                        name  = "OMNI_INSECURE"
                        value = var.omni_insecure_skip_tls_verify ? "true" : "false"
                      }
                    ]
                    command = [
                      "/bin/sh",
                      "-ec",
                      local.omni_karpenter_gc_script
                    ]
                  }
                ]
              }
            }
          }
        }
      }
    }),
  ])

  depends_on = [
    omni_cluster.this,
    omni_machine_set.karpenter,
  ]
}

data "helm_template" "omni_flux_operator" {
  count = local.use_omni_provider && var.enable_flux_operator ? 1 : 0

  name         = "flux-operator"
  repository   = "oci://ghcr.io/controlplaneio-fluxcd/charts"
  chart        = "flux-operator"
  version      = var.flux_operator_version != "" ? trimprefix(var.flux_operator_version, "v") : null
  namespace    = var.flux_operator_namespace
  include_crds = true
  kube_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")
}

resource "omni_kubernetes_manifest" "flux_operator" {
  count = local.use_omni_provider && var.enable_flux_operator ? 1 : 0

  cluster = omni_cluster.this[0].name
  name    = "flux-operator"
  weight  = 500
  mode    = "full"
  data = sensitive(join("\n---\n", [
    yamlencode({
      apiVersion = "v1"
      kind       = "Namespace"
      metadata = {
        name = var.flux_operator_namespace
      }
    }),
    data.helm_template.omni_flux_operator[0].manifest,
  ]))

  depends_on = [
    omni_cluster.this,
    omni_kubernetes_manifest.cilium,
    omni_kubernetes_manifest.hcloud_ccm,
    omni_kubernetes_manifest.hcloud_csi,
  ]
}
