locals {
  use_omni_provider = !var.omni_only && var.k8s_distro == "talos" && !var.enable_omni && nonsensitive(var.omni_service_account_key != "")
  use_external_omni = !var.omni_only && var.k8s_distro == "talos" && !var.enable_omni && !local.use_omni_provider && nonsensitive(var.omni_join_token != "")
  is_omni_talos     = var.k8s_distro == "talos" && (var.enable_omni || nonsensitive(var.omni_join_token != "") || nonsensitive(var.omni_service_account_key != ""))

  omni_provider_endpoint = var.omni_endpoint != "" ? (
    startswith(var.omni_endpoint, "https://") || startswith(var.omni_endpoint, "http://")
    ? trimsuffix(var.omni_endpoint, "/")
    : "https://${var.omni_endpoint}"
  ) : ""

  omni_siderolink_base_url = var.omni_endpoint != "" ? (
    startswith(var.omni_endpoint, "https://") || startswith(var.omni_endpoint, "http://")
    ? (length(regexall(":\\d+$", trimsuffix(var.omni_endpoint, "/"))) > 0 ? trimsuffix(var.omni_endpoint, "/") : "${trimsuffix(var.omni_endpoint, "/")}:8090")
    : "https://${var.omni_endpoint}:8090"
  ) : ""

  effective_omni_ca_cert = nonsensitive(var.omni_ca_cert != "") ? var.omni_ca_cert : (
    length(data.tls_certificate.omni) > 0 ? data.tls_certificate.omni[0].certificates[0].cert_pem : ""
  )

  omni_trusted_roots_doc = local.effective_omni_ca_cert != "" ? yamlencode({
    apiVersion   = "v1alpha1"
    kind         = "TrustedRootsConfig"
    name         = "omni-ca"
    certificates = local.effective_omni_ca_cert
  }) : ""

  omni_siderolink_user_data = local.use_external_omni ? join("\n---\n", compact([
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "SideroLinkConfig"
      apiUrl     = "${local.omni_siderolink_base_url}/?jointoken=${var.omni_join_token}"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "EventSinkConfig"
      endpoint   = "[fdae:41e4:649b:9303::1]:8091"
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KmsgLogConfig"
      name       = "omni-kmsg"
      url        = "tcp://[fdae:41e4:649b:9303::1]:8092"
    }),
    local.omni_trusted_roots_doc
  ])) : null
}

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

  load_balancer_id                       = hcloud_load_balancer.k8s_lb[0].id
  server_count                           = var.server_count
  cluster_prefix                         = local.cluster_prefix
  cluster_name                           = var.cluster_name
  cluster_token                          = local.k8s_cluster_token
  load_balancer_ip                       = hcloud_load_balancer.k8s_lb[0].ipv4
  enable_omni                            = local.is_omni_talos
  omni_ip                                = var.enable_omni ? module.omni[0].public_ip : var.omni_endpoint
  talos_version                          = var.talos_version
  k8s_data_volume_ids                    = [for v in hcloud_volume.k8s_data_vol : v.id]
  allow_scheduling_on_control_planes     = length(var.worker_groups) == 0
  subnetwork_cidr                        = var.subnetwork_cidr
  enable_hcloud_ccm                      = var.enable_hcloud_ccm
  enable_talos_disk_encryption           = var.enable_talos_disk_encryption
  enable_talos_kube_audit                = var.enable_talos_kube_audit
  talos_logging_destinations             = var.talos_logging_destinations
  enable_cp_nat_gateway                  = var.enable_nat_gateway && var.nat_gateway_mode == "control_plane"
  enable_kubespan                        = var.enable_kubespan
  kubespan_mtu                           = var.kubespan_mtu
  kubespan_advertise_kubernetes_networks = var.kubespan_advertise_kubernetes_networks
}

# Sidero Omni Submodule Call
module "omni" {
  count  = var.enable_omni || var.omni_only ? 1 : 0
  source = "./modules/omni"

  cluster_prefix            = local.cluster_prefix
  location                  = var.location
  omni_server_type          = var.omni_server_type
  os_image                  = var.os_image
  ssh_key_id                = hcloud_ssh_key.main.id
  firewall_id               = hcloud_firewall.k8s_fw.id
  network_id                = hcloud_network.k8s_net.id
  subnetwork_cidr           = var.subnetwork_cidr
  omni_volume_size          = var.omni_volume_size
  omni_auth_provider        = var.omni_auth_provider
  omni_admin_email          = var.omni_admin_email
  omni_admin_password       = var.omni_admin_password
  omni_gpg_private_key      = var.omni_gpg_private_key
  omni_auth0_domain         = var.omni_auth0_domain
  omni_auth0_client_id      = var.omni_auth0_client_id
  omni_github_client_id     = var.omni_github_client_id
  omni_github_client_secret = var.omni_github_client_secret
  omni_github_orgs          = var.omni_github_orgs
  omni_only                 = var.omni_only
  omni_domain               = var.omni_domain
  letsencrypt_email         = var.letsencrypt_email

  depends_on = [hcloud_network_subnet.k8s_subnet]
}

# Automatically build/upload Talos Linux Hetzner Cloud snapshot when no explicit talos_image is provided
resource "imager_image" "talos" {
  count        = !var.omni_only && var.k8s_distro == "talos" && var.talos_image == "" ? 1 : 0
  image_url    = "https://factory.talos.dev/image/${var.talos_schematic_id}/${var.talos_version}/hcloud-${startswith(var.server_type, "cax") ? "arm64" : "amd64"}.raw.xz"
  architecture = startswith(var.server_type, "cax") ? "arm" : "x86"
  location     = var.location
  server_type  = startswith(var.server_type, "cax") ? "cax11" : "cpx11"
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

  user_data = var.k8s_distro == "k3s" ? module.k3s[0].user_data[count.index] : (var.k8s_distro == "rke2" ? module.rke2[0].user_data[count.index] : (local.use_omni_provider ? join("\n---\n", compact([data.omni_machine_join_config.cp[count.index].config, local.omni_trusted_roots_doc])) : (local.use_external_omni ? local.omni_siderolink_user_data : (var.enable_omni ? null : module.talos[0].user_data[count.index]))))

  depends_on = [
    hcloud_network_subnet.k8s_subnet,
    hcloud_server.datastore,
    hcloud_load_balancer_service.k8s_lb_api
  ]

  lifecycle {
    ignore_changes = [network, image, user_data]
    precondition {
      condition     = !local.is_omni_talos || var.enable_omni || var.omni_endpoint != ""
      error_message = "omni_endpoint must be set when omni_join_token or omni_service_account_key is provided."
    }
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
    command = replace(<<-EOT
      set -euo pipefail
      for ip in ${join(" ", hcloud_server.k8s_server[*].ipv4_address)}; do
        echo "Waiting for Talos maintenance API on $ip:50000..."
        for i in $(seq 1 36); do
          if timeout 3 bash -c "</dev/tcp/$ip/50000" 2>/dev/null; then
            break
          fi
          sleep 5
        done
        talosctl apply-config --insecure --nodes "$ip" --endpoints "$ip" --file "${module.omni[0].join_config_path}"
      done
    EOT
    , "\r", "")
  }

  depends_on = [
    hcloud_server.k8s_server,
    module.omni
  ]
}
