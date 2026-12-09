locals {
  worker_nodes = var.omni_only ? {} : merge([
    for group_name, group in var.worker_groups : {
      for idx in range(group.count) : "${group_name}-${idx + 1}" => {
        group       = group_name
        index       = idx + 1
        node_type   = group.node_type
        volume_size = group.volume_size
        labels      = group.labels
        taints      = group.taints
      }
    }
  ]...)
}

# Optional Hetzner Cloud Volumes for worker nodes with volume_size > 0
resource "hcloud_volume" "worker_vol" {
  for_each = { for k, w in local.worker_nodes : k => w if w.volume_size > 0 }

  name      = "${local.cluster_prefix}-wk-${each.key}-vol"
  size      = each.value.volume_size
  location  = var.location
  format    = var.k8s_distro == "talos" ? null : "ext4"
  automount = false
}

# Worker Config Submodule
module "worker" {
  source = "./modules/worker"

  k8s_distro       = var.k8s_distro
  k8s_version      = var.k8s_version
  flannel_backend  = var.flannel_backend
  cluster_prefix   = local.cluster_prefix
  cluster_name     = var.cluster_name
  cluster_token    = local.k8s_cluster_token
  load_balancer_ip = var.omni_only ? "" : hcloud_load_balancer.k8s_lb[0].ipv4
  enable_omni      = local.is_omni_talos
  omni_ip          = var.enable_omni || var.omni_only ? module.omni[0].public_ip : var.omni_endpoint
  worker_groups    = var.omni_only ? {} : var.worker_groups
  worker_volume_ids = {
    for k, v in hcloud_volume.worker_vol : k => v.id
  }
  talos_version                                  = var.talos_version
  talos_machine_secrets                          = !var.omni_only && var.k8s_distro == "talos" ? module.talos[0].machine_secrets : null
  network_cidr                                   = var.network_cidr
  subnetwork_cidr                                = var.subnetwork_cidr
  enable_public_ipv4                             = !var.enable_nat_gateway
  enable_hcloud_ccm                              = var.enable_hcloud_ccm
  enable_talos_disk_encryption                   = var.enable_talos_disk_encryption
  enable_talos_worker_ephemeral_encryption       = var.enable_talos_worker_ephemeral_encryption
  talos_worker_ephemeral_encryption_key_provider = var.talos_worker_ephemeral_encryption_key_provider
  talos_worker_ephemeral_encryption_kms_endpoint = var.talos_worker_ephemeral_encryption_kms_endpoint
  talos_worker_ephemeral_encryption_passphrase   = var.talos_worker_ephemeral_encryption_passphrase
  enable_kubespan                                = var.enable_kubespan
  kubespan_mtu                                   = var.kubespan_mtu
  kubespan_advertise_kubernetes_networks         = var.kubespan_advertise_kubernetes_networks
}

# Worker Node Server Instances
resource "hcloud_server" "k8s_worker" {
  for_each = module.worker.workers

  name         = "${local.cluster_prefix}-wk-${each.key}"
  server_type  = each.value.node_type
  image        = var.k8s_distro == "talos" ? (var.talos_image != "" ? var.talos_image : imager_image.talos[0].image_id) : var.os_image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k8s_fw.id]
  labels = {
    "hcloud/node-group" = each.value.group
    "managed-by"        = "terraform"
  }

  public_net {
    ipv4_enabled = !var.enable_nat_gateway
    ipv6_enabled = false
  }

  network {
    network_id = hcloud_network.k8s_net.id
  }

  user_data = var.k8s_distro == "talos" && local.is_omni_talos ? (
    local.use_omni_provider ? join("\n---\n", compact([
      data.omni_machine_join_config.worker[each.key].config,
      local.omni_trusted_roots_doc,
      module.worker.ephemeral_volume_config_doc,
      lookup(module.worker.worker_volume_config_docs, each.key, ""),
      ])) : (
      local.use_external_omni ? join("\n---\n", compact([
        local.omni_siderolink_user_data,
        module.worker.ephemeral_volume_config_doc,
        lookup(module.worker.worker_volume_config_docs, each.key, ""),
      ])) : null
    )
  ) : module.worker.user_data[each.key]

  depends_on = [
    hcloud_network_subnet.k8s_subnet,
    hcloud_network_route.nat_egress,
    hcloud_server.k8s_server,
    null_resource.control_plane_nat
  ]

  lifecycle {
    ignore_changes = [network, image, user_data]
  }
}

# Attach Hetzner Cloud Volumes to Worker Nodes
resource "hcloud_volume_attachment" "worker_vol_attach" {
  for_each = hcloud_volume.worker_vol

  volume_id = each.value.id
  server_id = hcloud_server.k8s_worker[each.key].id
  automount = false
}
