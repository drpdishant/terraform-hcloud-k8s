# RKE2 Supervisor Load Balancer Service (Port 9345)
resource "hcloud_load_balancer_service" "k8s_lb_rke2_supervisor" {
  load_balancer_id = var.load_balancer_id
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

# Validation Guard: Enforce server_count >= 3 for RKE2 HA Production Use
resource "null_resource" "rke2_ha_check" {
  lifecycle {
    precondition {
      condition     = var.server_count >= 3
      error_message = "RKE2 is an enterprise distribution intended exclusively for HA production use and requires a minimum server_count of 3 (for embedded etcd quorum). Please set server_count >= 3 for RKE2, or use k8s_distro = \"k3s\" for single-node development."
    }
  }
}

locals {
  user_data = [
    for i in range(var.server_count) : templatefile("${path.module}/templates/cloud-init-rke2-server.yaml.tftpl", {
      k8s_version          = var.k8s_version
      flannel_backend      = var.flannel_backend
      cluster_token        = var.cluster_token
      use_external_db      = var.use_external_datastore
      is_additional_server = i > 0
      db_ip                = var.datastore_server_ip
      db_user              = "k8s"
      db_password          = var.db_password
      db_name              = "k8s"
      k8s_data_volume_id   = var.use_external_datastore ? "" : (length(var.k8s_data_volume_ids) > i ? var.k8s_data_volume_ids[i] : "")
      load_balancer_ip     = var.load_balancer_ip
    })
  ]
}
