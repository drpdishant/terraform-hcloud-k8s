locals {
  user_data = [
    for i in range(var.server_count) : templatefile("${path.module}/templates/cloud-init-k3s-server.yaml.tftpl", {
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
