variable "load_balancer_id" {
  description = "ID of the Hetzner Cloud Load Balancer"
  type        = string
}

variable "server_count" {
  description = "Number of control plane servers"
  type        = number
}

variable "cluster_name" {
  description = "Name prefix for the cluster"
  type        = string
}

variable "cluster_token" {
  description = "Bootstrap secret token"
  type        = string
  sensitive   = true
}

variable "load_balancer_ip" {
  description = "Public IP of the Hetzner Load Balancer"
  type        = string
}

variable "enable_omni" {
  description = "Set to true if Sidero Omni management is enabled"
  type        = bool
  default     = false
}

variable "omni_ip" {
  description = "IP address of the Sidero Omni server (if enabled)"
  type        = string
  default     = ""
}

variable "talos_version" {
  description = "Talos Linux release version"
  type        = string
  default     = "v1.8.0"
}

variable "k8s_data_volume_ids" {
  description = "List of Hetzner Cloud Volume IDs for control plane node data persistence"
  type        = list(string)
  default     = []
}
