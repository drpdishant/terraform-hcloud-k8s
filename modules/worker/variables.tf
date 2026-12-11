variable "k8s_distro" {
  description = "Kubernetes distribution ('k3s', 'rke2', or 'talos')"
  type        = string
}

variable "k8s_version" {
  description = "Kubernetes release tag or channel for K3s/RKE2"
  type        = string
}

variable "flannel_backend" {
  description = "Flannel CNI backend for K3s/RKE2"
  type        = string
  default     = "vxlan"
}

variable "cluster_prefix" {
  description = "Unique cluster prefix used for deterministic static worker hostnames"
  type        = string
  default     = ""
}

variable "cluster_name" {
  description = "Name of the Kubernetes cluster"
  type        = string
}

variable "cluster_token" {
  description = "Shared cluster bootstrap/join token"
  type        = string
  sensitive   = true
}

variable "load_balancer_ip" {
  description = "Public IP address of the Hetzner Load Balancer for control plane registration"
  type        = string
}

variable "enable_omni" {
  description = "Whether Sidero Omni is enabled for Talos registration"
  type        = bool
  default     = false
}

variable "omni_ip" {
  description = "Public IP address of the Sidero Omni management server"
  type        = string
  default     = ""
}

variable "worker_groups" {
  description = "Map of worker node groups with count, min_count, max_count, node_type, fallback_node_types, fallback_locations, volume_size, labels, and taints"
  type = map(object({
    count                          = optional(number, 1)
    min_count                      = optional(number)
    max_count                      = optional(number)
    node_type                      = optional(string, "cx23")
    fallback_node_types            = optional(list(string), [])
    fallback_locations             = optional(list(string), [])
    volume_size                    = optional(number, 0)
    encrypt_volume                 = optional(bool, false)
    volume_name                    = optional(string, "data")
    volume_filesystem_type         = optional(string, "xfs")
    volume_encryption_key_provider = optional(string, "nodeID")
    volume_encryption_kms_endpoint = optional(string, "")
    volume_encryption_passphrase   = optional(string, "")
    volume_encryption_cipher       = optional(string, "")
    labels                         = optional(map(string), {})
    taints                         = optional(list(string), [])
  }))
  default = {}
}

variable "worker_volume_ids" {
  description = "Map of worker key ('<group>-<index>') to attached Hetzner Cloud Volume ID"
  type        = map(string)
  default     = {}
}

variable "talos_version" {
  description = "Talos Linux release version for worker machine configuration"
  type        = string
  default     = "v1.14.5"
}

variable "talos_machine_secrets" {
  description = "Talos machine secrets from the Talos control plane module"
  type        = any
  default     = null
  sensitive   = true
}

variable "network_cidr" {
  description = "Private VPC network CIDR (used to compute the Hetzner VPC router gateway .1 for NAT egress)"
  type        = string
  default     = "10.0.0.0/16"
}

variable "subnetwork_cidr" {
  description = "Private subnetwork CIDR for Talos nodeIP selection (ensures Cilium/Flannel uses the private interface)"
  type        = string
  default     = "10.0.1.0/24"
}

variable "enable_public_ipv4" {
  description = "Whether worker nodes have a public IPv4 interface (false when using NAT gateway)"
  type        = bool
  default     = true
}

variable "enable_hcloud_ccm" {
  description = "Enable external cloud provider (hcloud-cloud-controller-manager) in Talos worker configuration"
  type        = bool
  default     = true
}

variable "enable_talos_disk_encryption" {
  description = "Enable Talos LUKS2 system disk encryption (STATE and EPHEMERAL using nodeID key; only supported on fresh ISO/PXE installs)"
  type        = bool
  default     = false
}

variable "enable_talos_worker_ephemeral_encryption" {
  description = "Enable LUKS2 encryption via VolumeConfig for Talos worker EPHEMERAL (/var) partition only"
  type        = bool
  default     = false
}

variable "talos_worker_ephemeral_encryption_key_provider" {
  description = "Key provider for Talos worker EPHEMERAL LUKS2 encryption ('nodeID', 'kms', 'tpm', or 'static')"
  type        = string
  default     = "nodeID"
}

variable "talos_worker_ephemeral_encryption_kms_endpoint" {
  description = "KMS endpoint URL when talos_worker_ephemeral_encryption_key_provider = 'kms'"
  type        = string
  default     = ""
}

variable "talos_worker_ephemeral_encryption_passphrase" {
  description = "Static passphrase when talos_worker_ephemeral_encryption_key_provider = 'static'"
  type        = string
  default     = ""
  sensitive   = true
}

variable "talos_logging_destinations" {
  description = "Optional Talos machine.logging.destinations entries for streaming Talos OS logs"
  type = list(object({
    endpoint = string
    format   = optional(string, "json_lines")
  }))
  default = []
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
