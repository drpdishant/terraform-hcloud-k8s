locals {
  group_metadata = {
    for group_name, group in var.worker_groups : group_name => {
      node_type           = group.node_type
      fallback_node_types = group.fallback_node_types
      fallback_locations  = group.fallback_locations
      min_count           = coalesce(group.min_count, group.count)
      max_count           = coalesce(group.max_count, group.count)
      labels              = merge(group.labels, { "hcloud/node-group" = group_name })
      taints              = group.taints
      taint_objects = [
        for t in group.taints : {
          key = (
            strcontains(join(":", slice(split(":", t), 0, length(split(":", t)) - 1)), "=")
            ? split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1)))[0]
            : join(":", slice(split(":", t), 0, length(split(":", t)) - 1))
          )
          value = (
            strcontains(join(":", slice(split(":", t), 0, length(split(":", t)) - 1)), "=")
            ? join("=", slice(split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1))), 1, length(split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1))))))
            : ""
          )
          effect = split(":", t)[length(split(":", t)) - 1]
        }
      ]
      talos_taints = {
        for t in group.taints :
        (strcontains(t, "=") ? split("=", t)[0] : split(":", t)[0]) =>
        (strcontains(t, "=") ? join("=", slice(split("=", t), 1, length(split("=", t)))) : split(":", t)[1])
      }
    }
  }

  worker_nodes = merge([
    for group_name, group in var.worker_groups : {
      for idx in range(group.count) : "${group_name}-${idx + 1}" => {
        group                          = group_name
        index                          = idx + 1
        node_type                      = group.node_type
        volume_size                    = group.volume_size
        encrypt_volume                 = group.encrypt_volume
        volume_name                    = group.volume_name
        volume_filesystem_type         = group.volume_filesystem_type
        volume_encryption_key_provider = group.volume_encryption_key_provider
        volume_encryption_kms_endpoint = group.volume_encryption_kms_endpoint
        volume_encryption_passphrase   = group.volume_encryption_passphrase
        volume_encryption_cipher       = group.volume_encryption_cipher
        labels                         = merge(group.labels, { "hcloud/node-group" = group_name })
        taints                         = group.taints
      }
    }
  ]...)

  encryption_specs_input = merge(
    var.k8s_distro == "talos" && var.enable_talos_worker_ephemeral_encryption && !var.enable_talos_disk_encryption ? {
      ephemeral = {
        key_provider = var.talos_worker_ephemeral_encryption_key_provider
        kms_endpoint = var.talos_worker_ephemeral_encryption_kms_endpoint
        passphrase   = var.talos_worker_ephemeral_encryption_passphrase
        cipher       = ""
      }
    } : {},
    {
      for k, w in local.worker_nodes : "vol-${k}" => {
        key_provider = w.volume_encryption_key_provider
        kms_endpoint = w.volume_encryption_kms_endpoint
        passphrase   = w.volume_encryption_passphrase
        cipher       = w.volume_encryption_cipher
      }
      if var.k8s_distro == "talos" && w.volume_size > 0 && w.encrypt_volume
    }
  )

  luks2_encryption_blocks = {
    for id, spec in local.encryption_specs_input : id => merge(
      {
        provider = "luks2"
        keys = [
          merge(
            { slot = 0 },
            lookup({
              nodeID = { nodeID = {} }
              tpm    = { tpm = {} }
              kms    = { kms = { endpoint = spec.kms_endpoint } }
              static = { static = { passphrase = spec.passphrase } }
            }, spec.key_provider, { nodeID = {} })
          )
        ]
      },
      spec.cipher != "" ? { cipher = spec.cipher } : {}
    )
  }

  # EPHEMERAL-only LUKS2 VolumeConfig for Talos workers (skips STATE so snapshots with pre-formatted STATE keep booting)
  ephemeral_volume_config_doc = contains(keys(local.luks2_encryption_blocks), "ephemeral") ? yamlencode({
    apiVersion = "v1alpha1"
    kind       = "VolumeConfig"
    name       = "EPHEMERAL"
    provisioning = {
      diskSelector = {
        match = "system_disk"
      }
      grow = true
    }
    encryption = local.luks2_encryption_blocks["ephemeral"]
  }) : ""

  # Per-instance UserVolumeConfig for attached Hetzner Cloud Volumes (hcloud_volume.worker_vol) on Talos workers
  worker_volume_config_docs = {
    for k, w in local.worker_nodes : k => yamlencode(merge(
      {
        apiVersion = "v1alpha1"
        kind       = "UserVolumeConfig"
        name       = w.volume_name
        provisioning = {
          diskSelector = {
            match = lookup(var.worker_volume_ids, k, "") != "" ? "'/dev/disk/by-id/scsi-0HC_Volume_${var.worker_volume_ids[k]}' in disk.symlinks && !system_disk" : "disk.transport == 'scsi' && !system_disk"
          }
          minSize = "1GiB"
          grow    = true
        }
        filesystem = {
          type = w.volume_filesystem_type
        }
      },
      w.encrypt_volume ? {
        encryption = local.luks2_encryption_blocks["vol-${k}"]
      } : {}
    ))
    if var.k8s_distro == "talos" && w.volume_size > 0
  }
}

check "talos_worker_encryption_inputs" {
  assert {
    condition = alltrue([
      for _, spec in local.encryption_specs_input : (
        (spec.key_provider != "kms" || spec.kms_endpoint != "") &&
        (spec.key_provider != "static" || nonsensitive(spec.passphrase != ""))
      )
    ])
    error_message = "KMS encryption requires a non-empty kms_endpoint and static encryption requires a non-empty passphrase."
  }
}

data "talos_machine_configuration" "worker" {
  for_each = var.k8s_distro == "talos" && !var.enable_omni ? local.group_metadata : {}

  cluster_name     = var.cluster_name
  machine_type     = "worker"
  cluster_endpoint = "https://${var.load_balancer_ip}:6443"
  machine_secrets  = var.talos_machine_secrets
  talos_version    = var.talos_version

  config_patches = compact([
    yamlencode(merge(
      {
        machine = merge(
          {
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
            network = merge(
              {
                interfaces = concat(
                  [
                    merge(
                      {
                        interface = "eth0"
                        dhcp      = true
                      },
                      var.enable_public_ipv4 ? {} : {
                        routes = [
                          {
                            network = "0.0.0.0/0"
                            gateway = cidrhost(var.network_cidr, 1)
                          },
                          {
                            network = "${cidrhost(var.network_cidr, 1)}/32"
                          }
                        ]
                      }
                    )
                  ],
                  var.enable_public_ipv4 ? [
                    {
                      interface = "eth1"
                      dhcp      = true
                    }
                  ] : []
                )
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
        cluster = var.enable_hcloud_ccm ? {
          externalCloudProvider = {
            enabled = true
          }
        } : {}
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
      length(each.value.labels) > 0 ? { labels = each.value.labels } : {},
      length(each.value.talos_taints) > 0 ? { taints = each.value.talos_taints } : {}
    )),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "ResolverConfig"
      hostDNS = {
        enabled              = true
        forwardKubeDNSToHost = true
        resolveMemberNames   = true
      }
    }),
    local.ephemeral_volume_config_doc
  ])
}

locals {
  # Per-group user_data used by Cluster Autoscaler (no per-instance volume attachment)
  group_user_data = {
    for group_name, g in local.group_metadata : group_name => (
      var.k8s_distro == "k3s" ? templatefile("${path.module}/templates/cloud-init-k3s-worker.yaml.tftpl", {
        k8s_version      = var.k8s_version
        flannel_backend  = var.flannel_backend
        cluster_token    = var.cluster_token
        load_balancer_ip = var.load_balancer_ip
        worker_volume_id = ""
        labels           = g.labels
        taints           = g.taints
        }) : (
        var.k8s_distro == "rke2" ? templatefile("${path.module}/templates/cloud-init-rke2-worker.yaml.tftpl", {
          k8s_version      = var.k8s_version
          cluster_token    = var.cluster_token
          load_balancer_ip = var.load_balancer_ip
          worker_volume_id = ""
          labels           = g.labels
          taints           = g.taints
          }) : (
          var.enable_omni ? templatefile("${path.module}/templates/cloud-init-talos-worker.yaml.tftpl", {
            cluster_name                           = var.cluster_name
            cluster_token                          = var.cluster_token
            load_balancer_ip                       = var.load_balancer_ip
            enable_omni                            = var.enable_omni
            omni_ip                                = var.omni_ip
            labels                                 = g.labels
            taints                                 = g.talos_taints
            enable_kubespan                        = var.enable_kubespan
            kubespan_mtu                           = var.kubespan_mtu
            kubespan_advertise_kubernetes_networks = var.kubespan_advertise_kubernetes_networks
            }) : join("\n---\n", [
            for doc in split("\n---\n", data.talos_machine_configuration.worker[group_name].machine_configuration) :
            doc if !strcontains(doc, "kind: KubeFlannelCNIConfig") && !strcontains(doc, "kind: KubeProxyConfig")
          ])
        )
      )
    )
  }

  # Per-instance user_data (supports optional per-instance Hetzner Cloud Volume)
  user_data = {
    for k, w in local.worker_nodes : k => (
      var.k8s_distro == "k3s" ? templatefile("${path.module}/templates/cloud-init-k3s-worker.yaml.tftpl", {
        k8s_version      = var.k8s_version
        flannel_backend  = var.flannel_backend
        cluster_token    = var.cluster_token
        load_balancer_ip = var.load_balancer_ip
        worker_volume_id = lookup(var.worker_volume_ids, k, "")
        labels           = w.labels
        taints           = w.taints
        }) : (
        var.k8s_distro == "rke2" ? templatefile("${path.module}/templates/cloud-init-rke2-worker.yaml.tftpl", {
          k8s_version      = var.k8s_version
          cluster_token    = var.cluster_token
          load_balancer_ip = var.load_balancer_ip
          worker_volume_id = lookup(var.worker_volume_ids, k, "")
          labels           = w.labels
          taints           = w.taints
          }) : (
          var.k8s_distro == "talos" && !var.enable_omni ? join("\n---\n", compact(concat(
            [
              for doc in split("\n---\n", local.group_user_data[w.group]) :
              doc if !strcontains(doc, "kind: HostnameConfig")
            ],
            [
              yamlencode({
                apiVersion = "v1alpha1"
                kind       = "HostnameConfig"
                auto       = "off"
                hostname   = "${var.cluster_prefix != "" ? var.cluster_prefix : var.cluster_name}-wk-${k}"
              }),
              lookup(local.worker_volume_config_docs, k, "")
            ]
          ))) : local.group_user_data[w.group]
        )
      )
    )
  }
}
