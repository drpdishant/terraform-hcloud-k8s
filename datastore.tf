resource "hcloud_volume" "datastore_vol" {
  name      = "${local.cluster_prefix}-db-vol"
  size      = var.datastore_volume_size
  location  = var.location
  format    = "ext4"
  automount = false
}

resource "hcloud_server" "datastore" {
  name         = "${local.cluster_prefix}-datastore"
  server_type  = var.datastore_type
  image        = "ubuntu-24.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k3s_fw.id]

  network {
    network_id = hcloud_network.k3s_net.id
    ip         = "10.0.1.10"
  }

  user_data = templatefile("${path.module}/templates/cloud-init-datastore.yaml.tftpl", {
    volume_id   = hcloud_volume.datastore_vol.id
    subnet_cidr = var.subnetwork_cidr
    db_password = local.k3s_db_password
  })

  depends_on = [
    hcloud_network_subnet.k3s_subnet
  ]
}

resource "hcloud_volume_attachment" "datastore_vol_attach" {
  volume_id = hcloud_volume.datastore_vol.id
  server_id = hcloud_server.datastore.id
  automount = false
}
