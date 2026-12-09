output "workers" {
  description = "Flattened map of worker node metadata keyed by '<group>-<index>'"
  value       = local.worker_nodes
}

output "user_data" {
  description = "Map of rendered cloud-init/Talos user_data keyed by '<group>-<index>'"
  value       = local.user_data
  sensitive   = true
}

output "group_metadata" {
  description = "Per-group metadata (node_type, min_count, max_count, labels, taints) keyed by group name"
  value       = local.group_metadata
}

output "group_user_data" {
  description = "Per-group rendered user_data (without instance volume ID) for Cluster Autoscaler"
  value       = local.group_user_data
  sensitive   = true
}

output "ephemeral_volume_config_doc" {
  description = "Talos VolumeConfig YAML document for EPHEMERAL LUKS2 encryption (empty string when disabled)"
  value       = local.ephemeral_volume_config_doc
  sensitive   = true
}

output "worker_volume_config_docs" {
  description = "Map of per-worker Talos UserVolumeConfig YAML documents keyed by '<group>-<index>'"
  value       = local.worker_volume_config_docs
  sensitive   = true
}
