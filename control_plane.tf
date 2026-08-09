# Hetzner Cloud Load Balancer for Kubernetes API Server Endpoint
resource "hcloud_load_balancer" "k8s_lb" {
  name               = "${local.cluster_prefix}-lb"
  load_balancer_type = "lb11"
  location           = var.location
}

resource "hcloud_load_balancer_network" "k8s_lb_net" {
  load_balancer_id = hcloud_load_balancer.k8s_lb.id
  network_id       = hcloud_network.k8s_net.id
}

resource "hcloud_load_balancer_service" "k8s_lb_api" {
  load_balancer_id = hcloud_load_balancer.k8s_lb.id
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

resource "hcloud_load_balancer_service" "k8s_lb_rke2_supervisor" {
  count            = var.k8s_distro == "rke2" ? 1 : 0
  load_balancer_id = hcloud_load_balancer.k8s_lb.id
  protocol         = "tcp"
  listen_port      = 9345
  destination_port = 9345

  health_check {
    protocol = "tcp"
    port     = 9345
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

resource "random_id" "server_id" {
  count       = var.server_count
  byte_length = 2
  keepers = {
    time       = timestamp()
    k8s_distro = var.k8s_distro
  }
}

# Validation Guard: Enforce server_count >= 3 for RKE2 HA Production Use
resource "null_resource" "rke2_ha_check" {
  lifecycle {
    precondition {
      condition     = var.k8s_distro != "rke2" || var.server_count >= 3
      error_message = "RKE2 is an enterprise distribution intended exclusively for HA production use and requires a minimum server_count of 3 (for embedded etcd quorum). Please set server_count >= 3 for RKE2, or use k8s_distro = \"k3s\" for single-node development."
    }
  }
}

# Control Plane Server Instance(s)
resource "hcloud_server" "k8s_server" {
  count        = var.server_count
  name         = "${local.cluster_prefix}-cp-${count.index + 1}-${random_id.server_id[count.index].hex}"
  server_type  = var.server_type
  image        = var.os_image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k8s_fw.id]

  network {
    network_id = hcloud_network.k8s_net.id
    ip         = local.use_static_ip ? cidrhost(var.subnetwork_cidr, 10 + count.index) : null
  }

  user_data = templatefile("${path.module}/templates/cloud-init-server.yaml.tftpl", {
    k8s_distro           = var.k8s_distro
    k8s_version          = var.k8s_version
    flannel_backend      = var.flannel_backend
    cluster_token        = local.k8s_cluster_token
    use_external_db      = local.use_external_datastore
    is_additional_server = count.index > 0
    db_ip                = local.use_external_datastore ? tolist(hcloud_server.datastore[0].network)[0].ip : ""
    db_user              = "k8s"
    db_password          = local.k8s_db_password
    db_name              = "k8s"
    k8s_data_volume_id   = local.use_external_datastore ? "" : hcloud_volume.k8s_data_vol[count.index].id
    load_balancer_ip     = hcloud_load_balancer.k8s_lb.ipv4
  })

  depends_on = [
    null_resource.rke2_ha_check,
    hcloud_network_subnet.k8s_subnet,
    hcloud_server.datastore,
    hcloud_load_balancer_service.k8s_lb_api
  ]

  lifecycle {
    create_before_destroy = true
  }
}

# Attach Control Plane Servers to Load Balancer
resource "hcloud_load_balancer_target" "k8s_lb_target" {
  count            = var.server_count
  type             = "server"
  load_balancer_id = hcloud_load_balancer.k8s_lb.id
  server_id        = hcloud_server.k8s_server[count.index].id
  use_private_ip   = true

  depends_on = [
    hcloud_load_balancer_network.k8s_lb_net
  ]
}

# Print Bootstrap / Cluster Join Token and full agent join command
resource "null_resource" "k8s_join_info" {
  triggers = {
    server_id  = hcloud_server.k8s_server[0].id
    lb_ip      = hcloud_load_balancer.k8s_lb.ipv4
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
echo "  curl -sfL https://get.rke2.io | RKE2_URL=https://${hcloud_load_balancer.k8s_lb.ipv4}:9345 RKE2_TOKEN=${local.k8s_cluster_token} sh -s - agent"
echo ""
echo "  Go-Task Incus RKE2 Agent Up Command:"
echo "  RKE2_SERVER=https://${hcloud_load_balancer.k8s_lb.ipv4}:9345 RKE2_TOKEN=${local.k8s_cluster_token} task incus:rke2-agent-up"
%{else~}
echo "  Full K3s Agent Join Command:"
echo "  curl -sfL https://get.k3s.io | K3S_URL=https://${hcloud_load_balancer.k8s_lb.ipv4}:6443 K3S_TOKEN=${local.k8s_cluster_token} sh -s - agent"
echo ""
echo "  Go-Task Incus K3s Agent Up Command:"
echo "  K3S_SERVER=https://${hcloud_load_balancer.k8s_lb.ipv4}:6443 K3S_TOKEN=${local.k8s_cluster_token} task incus:k3s-agent-up"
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
