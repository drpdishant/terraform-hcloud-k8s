output "node_pools" {
  description = "Karpenter NodePool and HCloudNodeClass definitions keyed by worker group"
  value       = local.node_pools
}

output "helm_chart_version" {
  description = "Installed karpenter-provider-hetzner Helm chart version"
  value       = local.helm_chart_version
}
