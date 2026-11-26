locals {
  group_metadata = {
    for group_name, group in var.worker_groups : group_name => {
      node_type = group.node_type
      min_count = coalesce(group.min_count, group.count)
      max_count = coalesce(group.max_count, group.count)
      labels    = merge(group.labels, { "hcloud/node-group" = group_name })
      taints    = group.taints
      taint_objects = [
        for t in group.taints : {
          key = (
            strcontains(join(":", slice(split(":", t), 0, length(split(":", t)) - 1)), "=")
            ? split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1)))[0]
            : join(":", slice(split(":", t), 0, length(split(":", t)) - 1))
          )
          value = (
            strcontains(join(":", slice(split(":", t), 0, length(split(":", t)) - 1)), "=")
            ? join("=", slice(split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1))), 1, length(split("=", join(":", slice(split(":", t), 0, length(split(":", t)) - 1))))))
            : ""
          )
          effect = split(":", t)[length(split(":", t)) - 1]
        }
      ]
      talos_taints = {
        for t in group.taints :
        (strcontains(t, "=") ? split("=", t)[0] : split(":", t)[0]) =>
        (strcontains(t, "=") ? join("=", slice(split("=", t), 1, length(split("=", t)))) : split(":", t)[1])
      }
    }
  }

  worker_nodes = merge([
    for group_name, group in var.worker_groups : {
      for idx in range(group.count) : "${group_name}-${idx + 1}" => {
        group       = group_name
        index       = idx + 1
        node_type   = group.node_type
        volume_size = group.volume_size
        labels      = merge(group.labels, { "hcloud/node-group" = group_name })
        taints      = group.taints
      }
    }
  ]...)
}

data "talos_machine_configuration" "worker" {
  for_each = var.k8s_distro == "talos" && !var.enable_omni ? local.group_metadata : {}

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
      length(each.value.talos_taints) > 0 ? { taints = each.value.talos_taints } : {}
    ))
  ]
}

locals {
  # Per-group user_data used by Cluster Autoscaler (no per-instance volume attachment)
  group_user_data = {
    for group_name, g in local.group_metadata : group_name => (
      var.k8s_distro == "k3s" ? templatefile("${path.module}/templates/cloud-init-k3s-worker.yaml.tftpl", {
        k8s_version      = var.k8s_version
        flannel_backend  = var.flannel_backend
        cluster_token    = var.cluster_token
        load_balancer_ip = var.load_balancer_ip
        worker_volume_id = ""
        labels           = g.labels
        taints           = g.taints
        }) : (
        var.k8s_distro == "rke2" ? templatefile("${path.module}/templates/cloud-init-rke2-worker.yaml.tftpl", {
          k8s_version      = var.k8s_version
          cluster_token    = var.cluster_token
          load_balancer_ip = var.load_balancer_ip
          worker_volume_id = ""
          labels           = g.labels
          taints           = g.taints
          }) : (
          var.enable_omni ? templatefile("${path.module}/templates/cloud-init-talos-worker.yaml.tftpl", {
            cluster_name     = var.cluster_name
            cluster_token    = var.cluster_token
            load_balancer_ip = var.load_balancer_ip
            enable_omni      = var.enable_omni
            omni_ip          = var.omni_ip
            labels           = g.labels
            taints           = g.talos_taints
            }) : join("\n---\n", [
            for doc in split("\n---\n", data.talos_machine_configuration.worker[group_name].machine_configuration) :
            doc if !strcontains(doc, "kind: KubeFlannelCNIConfig")
          ])
        )
      )
    )
  }

  # Per-instance user_data (supports optional per-instance Hetzner Cloud Volume)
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
        }) : local.group_user_data[w.group]
      )
    )
  }
}
