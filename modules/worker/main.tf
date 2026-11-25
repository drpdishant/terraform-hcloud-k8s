locals {
  worker_nodes = merge([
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

  # Convert Kubernetes taint strings ("key=value:Effect" or "key:Effect") to Talos nodeTaints map
  talos_taints = {
    for k, w in local.worker_nodes : k => {
      for t in w.taints :
      (strcontains(t, "=") ? split("=", t)[0] : split(":", t)[0]) =>
      (strcontains(t, "=") ? join("=", slice(split("=", t), 1, length(split("=", t)))) : split(":", t)[1])
    }
  }
}

data "talos_machine_configuration" "worker" {
  for_each = var.k8s_distro == "talos" && !var.enable_omni ? local.worker_nodes : {}

  cluster_name     = var.cluster_name
  machine_type     = "worker"
  cluster_endpoint = "https://${var.load_balancer_ip}:6443"
  machine_secrets  = var.talos_machine_secrets
  talos_version    = var.talos_version

  config_patches = [
    yamlencode({
      machine = {
        network = {
          interfaces = [
            {
              interface = "eth0"
              dhcp      = true
            },
            {
              interface = "eth1"
              dhcp      = true
            }
          ]
        }
      }
    }),
    yamlencode(merge(
      {
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"
        nodeIP = {
          validSubnets = [var.subnetwork_cidr]
        }
      },
      length(each.value.labels) > 0 ? { labels = each.value.labels } : {},
      length(local.talos_taints[each.key]) > 0 ? { taints = local.talos_taints[each.key] } : {}
    ))
  ]
}

locals {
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
          var.enable_omni ? templatefile("${path.module}/templates/cloud-init-talos-worker.yaml.tftpl", {
            cluster_name     = var.cluster_name
            cluster_token    = var.cluster_token
            load_balancer_ip = var.load_balancer_ip
            enable_omni      = var.enable_omni
            omni_ip          = var.omni_ip
            labels           = w.labels
            taints           = local.talos_taints[k]
          }) : data.talos_machine_configuration.worker[k].machine_configuration
        )
      )
    )
  }
}
