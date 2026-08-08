# Hetzner Cloud Load Balancer for Kubernetes API Server Endpoint
resource "hcloud_load_balancer" "k3s_lb" {
  name               = "${local.cluster_prefix}-lb"
  load_balancer_type = "lb11"
  location           = var.location
}

resource "hcloud_load_balancer_network" "k3s_lb_net" {
  load_balancer_id = hcloud_load_balancer.k3s_lb.id
  network_id       = hcloud_network.k3s_net.id
}

resource "hcloud_load_balancer_service" "k3s_lb_api" {
  load_balancer_id = hcloud_load_balancer.k3s_lb.id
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

resource "random_id" "server_id" {
  count       = var.server_count
  byte_length = 2
  keepers = {
    time = timestamp()
  }
}

# Control Plane Server Instance(s)
resource "hcloud_server" "k3s_server" {
  count        = var.server_count
  name         = "${local.cluster_prefix}-cp-${count.index + 1}-${random_id.server_id[count.index].hex}"
  server_type  = var.server_type
  image        = var.os_image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k3s_fw.id]

  network {
    network_id = hcloud_network.k3s_net.id
  }

  user_data = templatefile("${path.module}/templates/cloud-init-server.yaml.tftpl", {
    k3s_version        = var.k3s_version
    flannel_backend    = var.flannel_backend
    cluster_token      = local.k3s_cluster_token
    use_external_db    = local.use_external_datastore
    db_ip              = local.use_external_datastore ? tolist(hcloud_server.datastore[0].network)[0].ip : ""
    db_user            = "k3s"
    db_password        = local.k3s_db_password
    db_name            = "k3s"
    k3s_data_volume_id = local.use_external_datastore ? "" : hcloud_volume.k3s_data_vol[0].id
    load_balancer_ip   = hcloud_load_balancer.k3s_lb.ipv4
  })

  # CRITICAL: Enables seamless zero-downtime rolling updates without state loss
  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    hcloud_network_subnet.k3s_subnet,
    hcloud_server.datastore,
    hcloud_load_balancer_service.k3s_lb_api
  ]
}

# Attach Control Plane Servers to Load Balancer
resource "hcloud_load_balancer_target" "k3s_lb_target" {
  count            = var.server_count
  type             = "server"
  load_balancer_id = hcloud_load_balancer.k3s_lb.id
  server_id        = hcloud_server.k3s_server[count.index].id
  use_private_ip   = true

  depends_on = [
    hcloud_load_balancer_network.k3s_lb_net
  ]
}
