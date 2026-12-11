variable "load_balancer_id" {
  description = "ID of the Hetzner Cloud Load Balancer"
  type        = string
}

variable "server_count" {
  description = "Number of control plane servers"
  type        = number
}

variable "cluster_prefix" {
  description = "Unique cluster prefix used for deterministic control plane hostnames"
  type        = string
  default     = ""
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

variable "allow_scheduling_on_control_planes" {
  description = "Allow scheduling workloads on Talos control plane nodes (automatically enabled when no workers are defined)"
  type        = bool
  default     = false
}

variable "subnetwork_cidr" {
  description = "Private subnetwork CIDR for Talos nodeIP selection (ensures Cilium/Flannel uses the private interface)"
  type        = string
  default     = "10.0.1.0/24"
}

variable "enable_hcloud_ccm" {
  description = "Enable external cloud provider (hcloud-cloud-controller-manager) in Talos machine configuration"
  type        = bool
  default     = true
}

variable "enable_talos_disk_encryption" {
  description = "Enable Talos LUKS2 system disk encryption (STATE and EPHEMERAL using nodeID key; only supported on fresh ISO/PXE installs)"
  type        = bool
  default     = false
}

variable "enable_talos_kube_audit" {
  description = "Enable Kubernetes API server audit logging (/var/log/audit/kube/kube-apiserver.log) on Talos control-plane nodes"
  type        = bool
  default     = false
}

variable "talos_logging_destinations" {
  description = "Optional Talos machine.logging.destinations entries for streaming Talos OS logs"
  type = list(object({
    endpoint = string
    format   = optional(string, "json_lines")
  }))
  default = []
}

variable "enable_cp_nat_gateway" {
  description = "Enable IPv4 forwarding sysctl on Talos control plane nodes so they can act as NAT gateways"
  type        = bool
  default     = false
}

variable "enable_kubespan" {
  description = "Enable Talos KubeSpan WireGuard mesh and cluster discovery"
  type        = bool
  default     = false
}

variable "kubespan_mtu" {
  description = "MTU for the Talos KubeSpan WireGuard interface"
  type        = number
  default     = 1370
}

variable "kubespan_advertise_kubernetes_networks" {
  description = "Advertise Kubernetes pod/service networks over KubeSpan"
  type        = bool
  default     = false
}
