output "node_pools" {
  description = "Karpenter NodePool and HCloudNodeClass definitions keyed by worker group"
  value       = local.node_pools
}

output "helm_chart_version" {
  description = "Installed karpenter-provider-hetzner Helm chart version"
  value       = local.helm_chart_version
}

output "helm_values_yaml" {
  description = "Rendered Helm values YAML for karpenter-provider-hetzner"
  value       = local.helm_values_yaml
}

output "secrets_yaml" {
  description = "Kubernetes Secret manifests (hcloud-token and karpenter-userdata-*) for Karpenter"
  value       = local.secrets_yaml
  sensitive   = true
}

output "node_classes_and_pools_yaml" {
  description = "Rendered HCloudNodeClass and NodePool manifests for Karpenter"
  value       = local.node_classes_and_pools_yaml
}
