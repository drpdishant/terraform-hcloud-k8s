# Hetzner Cloud Load Balancer for Kubernetes API Server Endpoint
resource "hcloud_load_balancer" "k8s_lb" {
  count              = var.omni_only ? 0 : 1
  name               = "${local.cluster_prefix}-lb"
  load_balancer_type = "lb11"
  location           = var.location
}

resource "hcloud_load_balancer_network" "k8s_lb_net" {
  count            = var.omni_only ? 0 : 1
  load_balancer_id = hcloud_load_balancer.k8s_lb[0].id
  network_id       = hcloud_network.k8s_net.id
}

resource "hcloud_load_balancer_service" "k8s_lb_api" {
  count            = var.omni_only ? 0 : 1
  load_balancer_id = hcloud_load_balancer.k8s_lb[0].id
  protocol         = "tcp"
  listen_port      = 6443
  destination_port = 6443

  health_check {
    protocol = "tcp"
    port     = 6443
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

# K3s Submodule Call
module "k3s" {
  count  = !var.omni_only && var.k8s_distro == "k3s" ? 1 : 0
  source = "./modules/k3s"

  server_count           = var.server_count
  k8s_version            = var.k8s_version
  flannel_backend        = var.flannel_backend
  cluster_token          = local.k8s_cluster_token
  use_external_datastore = local.use_external_datastore
  datastore_server_ip    = local.use_external_datastore ? tolist(hcloud_server.datastore[0].network)[0].ip : ""
  db_password            = local.k8s_db_password
  load_balancer_ip       = hcloud_load_balancer.k8s_lb[0].ipv4
  k8s_data_volume_ids    = [for v in hcloud_volume.k8s_data_vol : v.id]
}

# RKE2 Submodule Call
module "rke2" {
  count  = !var.omni_only && var.k8s_distro == "rke2" ? 1 : 0
  source = "./modules/rke2"

  load_balancer_id       = hcloud_load_balancer.k8s_lb[0].id
  server_count           = var.server_count
  k8s_version            = var.k8s_version
  flannel_backend        = var.flannel_backend
  cluster_token          = local.k8s_cluster_token
  use_external_datastore = local.use_external_datastore
  datastore_server_ip    = local.use_external_datastore ? tolist(hcloud_server.datastore[0].network)[0].ip : ""
  db_password            = local.k8s_db_password
  load_balancer_ip       = hcloud_load_balancer.k8s_lb[0].ipv4
  k8s_data_volume_ids    = [for v in hcloud_volume.k8s_data_vol : v.id]
}

# Talos Submodule Call
module "talos" {
  count  = !var.omni_only && var.k8s_distro == "talos" ? 1 : 0
  source = "./modules/talos"

  load_balancer_id                   = hcloud_load_balancer.k8s_lb[0].id
  server_count                       = var.server_count
  cluster_prefix                     = local.cluster_prefix
  cluster_name                       = var.cluster_name
  cluster_token                      = local.k8s_cluster_token
  load_balancer_ip                   = hcloud_load_balancer.k8s_lb[0].ipv4
  enable_omni                        = var.enable_omni
  omni_ip                            = var.enable_omni ? module.omni[0].public_ip : ""
  talos_version                      = var.talos_version
  k8s_data_volume_ids                = [for v in hcloud_volume.k8s_data_vol : v.id]
  allow_scheduling_on_control_planes = length(var.worker_groups) == 0
  subnetwork_cidr                    = var.subnetwork_cidr
  enable_hcloud_ccm                  = var.enable_hcloud_ccm
  enable_talos_disk_encryption       = var.enable_talos_disk_encryption
  enable_cp_nat_gateway              = var.enable_nat_gateway && var.nat_gateway_mode == "control_plane"
}

# Sidero Omni Submodule Call
module "omni" {
  count  = var.enable_omni || var.omni_only ? 1 : 0
  source = "./modules/omni"

  cluster_prefix       = local.cluster_prefix
  location             = var.location
  omni_server_type     = var.omni_server_type
  os_image             = var.os_image
  ssh_key_id           = hcloud_ssh_key.main.id
  firewall_id          = hcloud_firewall.k8s_fw.id
  network_id           = hcloud_network.k8s_net.id
  subnetwork_cidr      = var.subnetwork_cidr
  omni_volume_size     = var.omni_volume_size
  omni_auth_provider   = var.omni_auth_provider
  omni_admin_email     = var.omni_admin_email
  omni_admin_password  = var.omni_admin_password
  omni_auth0_domain    = var.omni_auth0_domain
  omni_auth0_client_id = var.omni_auth0_client_id
  omni_only            = var.omni_only
  omni_domain          = var.omni_domain

  depends_on = [hcloud_network_subnet.k8s_subnet]
}

# Automatically build/upload Talos Linux Hetzner Cloud snapshot when no explicit talos_image is provided
resource "imager_image" "talos" {
  count        = !var.omni_only && var.k8s_distro == "talos" && var.talos_image == "" ? 1 : 0
  image_url    = "https://factory.talos.dev/image/${var.talos_schematic_id}/${var.talos_version}/hcloud-${startswith(var.server_type, "cax") ? "arm64" : "amd64"}.raw.xz"
  architecture = startswith(var.server_type, "cax") ? "arm" : "x86"
  location     = var.location
  server_type  = var.server_type
  description  = "talos-${var.talos_version}-${startswith(var.server_type, "cax") ? "arm64" : "amd64"}"
  labels = {
    os        = "talos"
    version   = var.talos_version
    arch      = startswith(var.server_type, "cax") ? "arm" : "x86"
    schematic = substr(var.talos_schematic_id, 0, 12)
  }
  timeouts {
    create = "15m"
  }
}

# Common Control Plane Server Instance(s)
resource "hcloud_server" "k8s_server" {
  count        = var.omni_only ? 0 : var.server_count
  name         = "${local.cluster_prefix}-cp-${count.index + 1}"
  server_type  = var.server_type
  image        = var.k8s_distro == "talos" ? (var.talos_image != "" ? var.talos_image : imager_image.talos[0].image_id) : var.os_image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k8s_fw.id]

  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  network {
    network_id = hcloud_network.k8s_net.id
    ip         = local.use_static_ip ? cidrhost(var.subnetwork_cidr, 10 + count.index) : null
  }

  user_data = var.k8s_distro == "k3s" ? module.k3s[0].user_data[count.index] : (var.k8s_distro == "rke2" ? module.rke2[0].user_data[count.index] : (var.enable_omni ? null : module.talos[0].user_data[count.index]))

  depends_on = [
    hcloud_network_subnet.k8s_subnet,
    hcloud_server.datastore,
    hcloud_load_balancer_service.k8s_lb_api
  ]

  lifecycle {
    ignore_changes = [network, image, user_data]
  }
}

# Attach Control Plane Servers to Load Balancer
resource "hcloud_load_balancer_target" "k8s_lb_target" {
  count            = var.omni_only ? 0 : var.server_count
  type             = "server"
  load_balancer_id = hcloud_load_balancer.k8s_lb[0].id
  server_id        = hcloud_server.k8s_server[count.index].id
  use_private_ip   = true

  depends_on = [
    hcloud_load_balancer_network.k8s_lb_net
  ]
}

# Print Bootstrap / Cluster Join Token and full agent join command
resource "null_resource" "k8s_join_info" {
  count = var.omni_only ? 0 : 1

  triggers = {
    server_id  = hcloud_server.k8s_server[0].id
    lb_ip      = hcloud_load_balancer.k8s_lb[0].ipv4
    k8s_distro = var.k8s_distro
  }

  provisioner "local-exec" {
    command = <<EOT
echo ""
echo "=========================================================================="
echo "  ${upper(var.k8s_distro)} CLUSTER JOIN & AGENT INFORMATION"
echo "=========================================================================="
echo "  Bootstrap / Cluster Join Token:"
echo "  ${local.k8s_cluster_token}"
echo ""
%{if var.k8s_distro == "rke2"~}
echo "  Full RKE2 Agent Join Command:"
echo "  ${module.rke2[0].agent_join_command}"
echo ""
echo "  Go-Task Incus RKE2 Agent Up Command:"
echo "  ${module.rke2[0].agent_task_command}"
%{else}%{if var.k8s_distro == "talos"~}
echo "  Talos API Endpoint:"
echo "  https://${hcloud_load_balancer.k8s_lb[0].ipv4}:50000"
echo ""
echo "  Talosctl Kubeconfig Command:"
echo "  ${module.talos[0].kubeconfig_command}"
%{else~}
echo "  Full K3s Agent Join Command:"
echo "  ${module.k3s[0].agent_join_command}"
echo ""
echo "  Go-Task Incus K3s Agent Up Command:"
echo "  ${module.k3s[0].agent_task_command}"
%{endif}%{endif~}
%{if var.enable_omni~}
echo ""
echo "  Sidero Omni Web Management Console:"
echo "  ${module.omni[0].web_ui_url}"
%{endif~}
echo "=========================================================================="
echo ""
EOT
  }

  depends_on = [
    hcloud_server.k8s_server,
    hcloud_load_balancer_target.k8s_lb_target
  ]
}

# Automatically register Talos nodes with Omni in maintenance mode using extracted join config
resource "null_resource" "talos_omni_join" {
  count = !var.omni_only && var.k8s_distro == "talos" && var.enable_omni && var.omni_auth_provider == "dex" && var.talos_image != "" ? 1 : 0

  triggers = {
    server_ids       = join(",", hcloud_server.k8s_server[*].id)
    join_config_path = module.omni[0].join_config_path
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      for ip in ${join(" ", hcloud_server.k8s_server[*].ipv4_address)}; do
        echo "Waiting for Talos maintenance API on $ip:50000..."
        for i in $(seq 1 36); do
          if nc -z -w 3 "$ip" 50000 2>/dev/null; then
            break
          fi
          sleep 5
        done
        talosctl apply-config --insecure --nodes "$ip" --endpoints "$ip" --file "${module.omni[0].join_config_path}"
      done
    EOT
  }

  depends_on = [
    hcloud_server.k8s_server,
    module.omni
  ]
}
