# Declarative Talos cluster creation & machine onboarding via siderolabs/omni provider

data "tls_certificate" "omni" {
  count = (local.use_omni_provider || local.use_external_omni) && nonsensitive(var.omni_ca_cert == "") && var.omni_insecure_skip_tls_verify && var.omni_endpoint != "" ? 1 : 0

  url          = replace(local.omni_siderolink_base_url, "/^https?:\\/\\//", "tls://")
  verify_chain = false
}

resource "omni_join_token" "cluster" {
  count = local.use_omni_provider && var.omni_join_token == "" ? 1 : 0

  name = substr("${local.cluster_prefix}-join", 0, 16)
}

data "omni_machine_join_config" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  token_id        = var.omni_join_token != "" ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = {
    cluster = var.cluster_name
    role    = "controlplane"
    node    = "${local.cluster_prefix}-cp-${count.index + 1}"
  }
}

data "omni_machine_join_config" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  token_id        = var.omni_join_token != "" ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = merge(each.value.labels, {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-wk-${each.key}"
  })
}

resource "omni_machine_wait" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  labels = {
    cluster = var.cluster_name
    role    = "controlplane"
    node    = "${local.cluster_prefix}-cp-${count.index + 1}"
  }
  triggers = {
    server_id = hcloud_server.k8s_server[count.index].id
  }
  remove_on_destroy = true
}

resource "omni_machine_wait" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  labels = {
    cluster = var.cluster_name
    role    = "worker"
    node    = "${local.cluster_prefix}-wk-${each.key}"
  }
  triggers = {
    server_id = hcloud_server.k8s_worker[each.key].id
  }
  remove_on_destroy = true
}

resource "omni_cluster" "this" {
  count = local.use_omni_provider ? 1 : 0

  name               = var.cluster_name
  talos_version      = trimprefix(var.talos_version, "v")
  kubernetes_version = trimprefix(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+", var.k8s_version), "v")
}

resource "omni_config_patch" "network" {
  count = local.use_omni_provider && var.enable_hcloud_ccm ? 1 : 0

  name    = "hcloud-ccm"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    cluster = {
      externalCloudProvider = {
        enabled = true
      }
    }
  })
}

resource "omni_config_patch" "kubenode" {
  count = local.use_omni_provider ? 1 : 0

  name    = "hcloud-kubenode-ip"
  cluster = omni_cluster.this[0].name
  data = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeNodeConfig"
    nodeIP = {
      validSubnets = [var.subnetwork_cidr]
    }
  })
}

resource "omni_machine_set" "controlplane" {
  count = local.use_omni_provider ? 1 : 0

  cluster = omni_cluster.this[0].name
  role    = "controlplane"
}

resource "omni_machine_set_node" "cp" {
  count = local.use_omni_provider ? var.server_count : 0

  cluster     = omni_cluster.this[0].name
  machine_set = omni_machine_set.controlplane[0].id
  machine_id  = omni_machine_wait.cp[count.index].machine_id
}

resource "omni_machine_set" "workers" {
  count = local.use_omni_provider && length(local.worker_nodes) > 0 ? 1 : 0

  cluster = omni_cluster.this[0].name
  role    = "workers"
}

resource "omni_machine_set_node" "worker" {
  for_each = local.use_omni_provider ? local.worker_nodes : {}

  cluster     = omni_cluster.this[0].name
  machine_set = omni_machine_set.workers[0].id
  machine_id  = omni_machine_wait.worker[each.key].machine_id
}

resource "omni_cluster_wait" "this" {
  count = local.use_omni_provider ? 1 : 0

  cluster     = omni_cluster.this[0].name
  machine_ids = concat(omni_machine_wait.cp[*].machine_id, [for w in omni_machine_wait.worker : w.machine_id])

  depends_on = [
    omni_machine_set_node.cp,
    omni_machine_set_node.worker,
    omni_config_patch.network,
    omni_config_patch.kubenode
  ]
}

locals {
  enable_omni_karpenter = local.use_omni_provider && var.enable_worker_autoscaler && var.worker_autoscaler_provider == "karpenter" && length(var.worker_groups) > 0

  omni_karpenter_user_data = {
    for group_name, _ in var.worker_groups : group_name => join("\n---\n", compact([
      try(data.omni_machine_join_config.karpenter[group_name].config, ""),
      local.omni_trusted_roots_doc
    ]))
  }
}

data "omni_machine_join_config" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  token_id        = nonsensitive(var.omni_join_token != "") ? var.omni_join_token : omni_join_token.cluster[0].id
  use_grpc_tunnel = var.omni_use_grpc_tunnel
  machine_labels = merge(each.value.labels, {
    cluster           = var.cluster_name
    role              = "worker"
    "karpenter-group" = each.key
  })
}

resource "omni_machine_class" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  name = substr("${local.cluster_prefix}-${each.key}", 0, 63)
  match_labels = [
    "cluster = ${var.cluster_name}",
    "karpenter-group = ${each.key}"
  ]
}

resource "omni_machine_set" "karpenter" {
  for_each = local.enable_omni_karpenter ? var.worker_groups : {}

  cluster = omni_cluster.this[0].name
  name    = "karpenter-${each.key}"
  role    = "workers"

  machine_class = {
    name            = omni_machine_class.karpenter[each.key].name
    allocation_type = "Unlimited"
  }
}

resource "omni_config_patch" "karpenter_group" {
  for_each = {
    for group_name, g in module.worker.group_metadata : group_name => g
    if local.enable_omni_karpenter && (length(g.labels) > 0 || length(g.talos_taints) > 0)
  }

  name    = "karpenter-${each.key}"
  cluster = omni_cluster.this[0].name
  selector = {
    machine_set = omni_machine_set.karpenter[each.key].id
  }
  data = yamlencode({
    machine = merge(
      length(each.value.labels) > 0 ? { nodeLabels = each.value.labels } : {},
      length(each.value.talos_taints) > 0 ? { nodeTaints = each.value.talos_taints } : {}
    )
  })
}
