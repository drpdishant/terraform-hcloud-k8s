output "workers" {
  description = "Flattened map of worker node metadata keyed by '<group>-<index>'"
  value       = local.worker_nodes
}

output "user_data" {
  description = "Map of rendered cloud-init/Talos user_data keyed by '<group>-<index>'"
  value       = local.user_data
  sensitive   = true
}
