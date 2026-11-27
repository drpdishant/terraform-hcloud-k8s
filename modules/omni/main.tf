# Generate Dex OIDC Admin Password if not explicitly provided
resource "random_password" "omni_admin_password" {
  length  = 20
  special = false
}

# Generate unique Account UUID for Sidero Omni installation
resource "random_uuid" "omni_account_id" {}

locals {
  admin_password = var.omni_admin_password != "" ? var.omni_admin_password : random_password.omni_admin_password.result
  omni_endpoint  = var.omni_domain != "" ? var.omni_domain : hcloud_load_balancer.omni_lb.ipv4
  omni_tcp_ports = var.omni_auth_provider == "dex" ? [443, 8090, 8100, 5556] : [443, 8090, 8100]
}

# Persistent Primary IPv4 for Sidero Omni Server (keeps UDP 50180 SideroLink WireGuard IP stable across rotations)
resource "hcloud_primary_ip" "omni_ipv4" {
  name        = "${var.cluster_prefix}-omni-ip"
  type        = "ipv4"
  location    = var.location
  auto_delete = false
}

# Dedicated Hetzner Cloud Load Balancer for Sidero Omni TCP/HTTPS/gRPC Endpoints
resource "hcloud_load_balancer" "omni_lb" {
  name               = "${var.cluster_prefix}-omni-lb"
  load_balancer_type = "lb11"
  location           = var.location
}

resource "hcloud_load_balancer_network" "omni_lb_net" {
  load_balancer_id = hcloud_load_balancer.omni_lb.id
  network_id       = var.network_id
}

resource "hcloud_load_balancer_service" "omni_lb_services" {
  for_each = toset([for p in local.omni_tcp_ports : tostring(p)])

  load_balancer_id = hcloud_load_balancer.omni_lb.id
  protocol         = "tcp"
  listen_port      = tonumber(each.value)
  destination_port = tonumber(each.value)

  health_check {
    protocol = "tcp"
    port     = tonumber(each.value)
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

# Generate TLS Private Key & Self-Signed Certificate for Sidero Omni & Dex HTTPS
resource "tls_private_key" "omni_tls" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "omni_tls" {
  private_key_pem = tls_private_key.omni_tls.private_key_pem

  subject {
    common_name  = "${var.cluster_prefix}-omni"
    organization = "Sidero Labs Omni"
  }

  ip_addresses = [
    hcloud_load_balancer.omni_lb.ipv4,
    hcloud_primary_ip.omni_ipv4.ip_address,
    "127.0.0.1"
  ]

  dns_names = compact([
    var.omni_domain,
    "omni.internal",
    "auth.internal",
    "localhost"
  ])

  validity_period_hours = 87600 # 10 years

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]
}

# Generate GPG / PGP Private Encryption Key for Sidero Omni etcd Database
resource "tls_private_key" "omni_gpg" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

# Dedicated Hetzner Volume for Sidero Omni Data & State Persistence
resource "hcloud_volume" "omni_data_vol" {
  name      = "${var.cluster_prefix}-omni-data-vol"
  size      = var.omni_volume_size
  location  = var.location
  format    = "ext4"
  automount = false
}

resource "random_id" "omni_id" {
  byte_length = 2
  keepers = {
    cluster_prefix = var.cluster_prefix
  }
}

# Sidero Omni Management Server Instance
resource "hcloud_server" "omni_server" {
  name         = "${var.cluster_prefix}-omni-${random_id.omni_id.hex}"
  server_type  = var.omni_server_type
  image        = var.os_image
  location     = var.location
  ssh_keys     = [var.ssh_key_id]
  firewall_ids = [var.firewall_id]

  public_net {
    ipv4_enabled = true
    ipv4         = hcloud_primary_ip.omni_ipv4.id
    ipv6_enabled = false
  }

  network {
    network_id = var.network_id
  }

  user_data = templatefile("${path.module}/templates/cloud-init-omni.yaml.tftpl", {
    omni_account_id      = random_uuid.omni_account_id.result
    omni_volume_id       = hcloud_volume.omni_data_vol.id
    cluster_prefix       = var.cluster_prefix
    subnet_cidr          = var.subnetwork_cidr
    omni_endpoint        = local.omni_endpoint
    omni_lb_ip           = hcloud_load_balancer.omni_lb.ipv4
    omni_primary_ip      = hcloud_primary_ip.omni_ipv4.ip_address
    omni_domain          = var.omni_domain
    tls_cert_pem         = tls_self_signed_cert.omni_tls.cert_pem
    tls_key_pem          = tls_private_key.omni_tls.private_key_pem
    gpg_key_pem          = tls_private_key.omni_gpg.private_key_pem
    omni_auth_provider   = var.omni_auth_provider
    omni_admin_email     = var.omni_admin_email
    omni_admin_password  = local.admin_password
    omni_auth0_domain    = var.omni_auth0_domain
    omni_auth0_client_id = var.omni_auth0_client_id
  })

  lifecycle {
    ignore_changes = [network]
  }
}

resource "hcloud_load_balancer_target" "omni_lb_target" {
  type             = "server"
  load_balancer_id = hcloud_load_balancer.omni_lb.id
  server_id        = hcloud_server.omni_server.id
  use_private_ip   = true

  depends_on = [
    hcloud_load_balancer_network.omni_lb_net,
    hcloud_load_balancer_service.omni_lb_services
  ]
}

resource "hcloud_volume_attachment" "omni_data_vol_attach" {
  volume_id = hcloud_volume.omni_data_vol.id
  server_id = hcloud_server.omni_server.id
  automount = false
}

# Extract SideroLink init-token & join config from Omni via Load Balancer endpoint
resource "null_resource" "omni_init_token" {
  count = !var.omni_only && var.omni_auth_provider == "dex" ? 1 : 0

  triggers = {
    omni_server_id = hcloud_server.omni_server.id
    omni_endpoint  = local.omni_endpoint
    omni_account   = random_uuid.omni_account_id.result
  }

  provisioner "local-exec" {
    command = "${path.module}/scripts/fetch-init-token.sh"
    environment = {
      OMNI_IP             = local.omni_endpoint
      OMNI_LB_IP          = hcloud_load_balancer.omni_lb.ipv4
      OMNI_ADMIN_EMAIL    = var.omni_admin_email
      OMNI_ADMIN_PASSWORD = local.admin_password
      OUT_DIR             = "${path.root}/tests/.tmp/omni-${var.cluster_prefix}"
    }
  }

  depends_on = [
    hcloud_server.omni_server,
    hcloud_volume_attachment.omni_data_vol_attach,
    hcloud_load_balancer_target.omni_lb_target
  ]
}
