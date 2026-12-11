# Talos Linux API Load Balancer Service (Port 50000)
resource "hcloud_load_balancer_service" "k8s_lb_talos_api" {
  load_balancer_id = var.load_balancer_id
  protocol         = "tcp"
  listen_port      = 50000
  destination_port = 50000

  health_check {
    protocol = "tcp"
    port     = 50000
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

resource "talos_machine_secrets" "this" {
  count         = var.enable_omni ? 0 : 1
  talos_version = var.talos_version
}

data "talos_machine_configuration" "controlplane" {
  count            = var.enable_omni ? 0 : 1
  cluster_name     = var.cluster_name
  machine_type     = "controlplane"
  cluster_endpoint = "https://${var.load_balancer_ip}:6443"
  machine_secrets  = talos_machine_secrets.this[0].machine_secrets
  talos_version    = var.talos_version

  config_patches = [
    yamlencode(merge(
      {
        machine = merge(
          {
            certSANs = [var.load_balancer_ip]
            time = {
              servers = [
                "ntp1.hetzner.de",
                "ntp2.hetzner.com",
                "ntp3.hetzner.net",
                "time.cloudflare.com"
              ]
            }
            sysctls = merge(
              {
                "net.core.somaxconn"          = "65535"
                "net.core.netdev_max_backlog" = "4096"
              },
              var.enable_cp_nat_gateway ? {
                "net.ipv4.ip_forward" = "1"
              } : {}
            )
            network = merge(
              {
                interfaces = [
                  {
                    interface = "eth0"
                    dhcp      = true
                  },
                  {
                    interface = "eth1"
                    dhcp      = true
                  }
                ]
              },
              var.enable_kubespan ? {
                kubespan = {
                  enabled                     = true
                  mtu                         = var.kubespan_mtu
                  advertiseKubernetesNetworks = var.kubespan_advertise_kubernetes_networks
                }
              } : {}
            )
          },
          var.enable_talos_disk_encryption ? {
            systemDiskEncryption = {
              state = {
                provider = "luks2"
                keys     = [{ nodeID = {}, slot = 0 }]
              }
              ephemeral = {
                provider = "luks2"
                keys     = [{ nodeID = {}, slot = 0 }]
              }
            }
          } : {},
          length(var.talos_logging_destinations) > 0 ? {
            logging = {
              destinations = [
                for d in var.talos_logging_destinations : {
                  endpoint = d.endpoint
                  format   = d.format
                }
              ]
            }
          } : {}
        )
        cluster = merge(
          var.enable_hcloud_ccm ? {
            externalCloudProvider = {
              enabled = true
            }
          } : {},
          var.enable_talos_kube_audit ? {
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
          } : {}
        )
      }
    )),
    yamlencode(merge(
      {
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"
        nodeIP = {
          validSubnets = [var.subnetwork_cidr]
        }
      },
      var.allow_scheduling_on_control_planes ? { taints = {} } : {}
    )),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "ResolverConfig"
      hostDNS = {
        enabled              = true
        forwardKubeDNSToHost = true
        resolveMemberNames   = true
      }
    })
  ]
}

locals {
  controlplane_config = var.enable_omni ? "" : join("\n---\n", [
    for doc in split("\n---\n", data.talos_machine_configuration.controlplane[0].machine_configuration) :
    doc if !strcontains(doc, "kind: KubeFlannelCNIConfig") && !strcontains(doc, "kind: KubeProxyConfig") && !strcontains(doc, "kind: HostnameConfig")
  ])

  user_data = [
    for i in range(var.server_count) : var.enable_omni ? templatefile("${path.module}/templates/cloud-init-talos-server.yaml.tftpl", {
      cluster_name                           = var.cluster_name
      cluster_token                          = var.cluster_token
      load_balancer_ip                       = var.load_balancer_ip
      enable_omni                            = var.enable_omni
      omni_ip                                = var.omni_ip
      node_index                             = i
      enable_kubespan                        = var.enable_kubespan
      kubespan_mtu                           = var.kubespan_mtu
      kubespan_advertise_kubernetes_networks = var.kubespan_advertise_kubernetes_networks
      }) : join("\n---\n", [
      local.controlplane_config,
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        auto       = "off"
        hostname   = "${var.cluster_prefix != "" ? var.cluster_prefix : var.cluster_name}-cp-${i + 1}"
      })
    ])
  ]
}
