output "vswitch_id" {
  description = "Hetzner Robot vSwitch ID bridging dedicated servers to the Hetzner Cloud network"
  value       = local.effective_vswitch_id
}

output "robot_nodes" {
  description = "Onboarded Hetzner Robot Talos worker node details"
  value = {
    for name, s in local.server_metadata : name => {
      server_number = s.server_number
      public_ip     = s.public_ip
      private_ip    = s.private_ip
      vswitch_vlan  = var.vswitch_vlan
    }
  }
}

output "storage_config_docs" {
  description = "Rendered Talos VolumeConfig and UserVolumeConfig YAML documents per Robot server"
  value       = local.storage_volume_docs
}
