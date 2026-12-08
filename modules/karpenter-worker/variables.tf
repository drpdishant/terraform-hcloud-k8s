variable "cluster_name" {
  description = "Unique cluster name used by Karpenter to scope managed Hetzner servers"
  type        = string
}

variable "hcloud_token" {
  description = "Hetzner Cloud API token"
  type        = string
  sensitive   = true
}

variable "k8s_distro" {
  description = "Kubernetes distribution ('k3s', 'rke2', or 'talos')"
  type        = string
}

variable "talos_version" {
  description = "Talos Linux version for HCloudNodeClass imageSelector"
  type        = string
  default     = "v1.14.5"
}

variable "talos_schematic_id" {
  description = "Talos Image Factory schematic ID prefix matcher for HCloudNodeClass imageSelector (empty when using custom talos_image)"
  type        = string
  default     = ""
}

variable "placement_group_strategy" {
  description = "Hetzner placement group strategy for HCloudNodeClass ('none' or 'spread')"
  type        = string
  default     = "none"
}

variable "os_image" {
  description = "Base OS image name for Ubuntu-based distros (k3s/rke2)"
  type        = string
  default     = "ubuntu-24.04"
}

variable "location" {
  description = "Hetzner Cloud location (e.g., fsn1, nbg1, hel1)"
  type        = string
}

variable "fallback_locations" {
  description = "Default fallback Hetzner Cloud locations (e.g., ['nbg1', 'hel1']) for HCloudNodeClass when per-group fallback_locations is empty"
  type        = list(string)
  default     = []
}

variable "network_id" {
  description = "Hetzner Cloud private network ID"
  type        = string
}

variable "firewall_id" {
  description = "Hetzner Cloud firewall ID"
  type        = string
}

variable "ssh_key_id" {
  description = "Hetzner Cloud SSH key ID"
  type        = string
}

variable "karpenter_version" {
  description = "karpenter-provider-hetzner Helm chart version (e.g., v3.1.0)"
  type        = string
  default     = "v3.1.0"
}

variable "enable_public_ipv4" {
  description = "Assign public IPv4 addresses to Karpenter-provisioned worker servers (set false when using a NAT gateway)"
  type        = bool
  default     = true
}

variable "cp_ip" {
  description = "Public IP of the first control plane node (for K3s/RKE2 kubeconfig fetch)"
  type        = string
}

variable "lb_ip" {
  description = "Public IP of the Kubernetes API Load Balancer"
  type        = string
}

variable "kubeconfig_raw" {
  description = "Raw kubeconfig content (for Talos clusters)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "ssh_private_key" {
  description = "SSH private key PEM for fetching kubeconfig on K3s/RKE2"
  type        = string
  default     = ""
  sensitive   = true
}

variable "group_metadata" {
  description = "Per-group worker metadata from module.worker.group_metadata"
  type = map(object({
    node_type           = string
    fallback_node_types = optional(list(string), [])
    fallback_locations  = optional(list(string), [])
    min_count           = number
    max_count           = number
    labels              = map(string)
    taints              = list(string)
    taint_objects = list(object({
      key    = string
      value  = string
      effect = string
    }))
  }))
}

variable "group_user_data" {
  description = "Per-group rendered user_data from module.worker.group_user_data"
  type        = map(string)
  sensitive   = true
}

variable "omni_cluster_name" {
  description = "Omni cluster name when deploying Karpenter into an Omni-managed Talos cluster"
  type        = string
  default     = ""
}

variable "omni_endpoint" {
  description = "Omni API endpoint URL for omnictl kubeconfig"
  type        = string
  default     = ""
}

variable "omni_service_account_key" {
  description = "Omni service account key for omnictl kubeconfig"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_insecure_skip_tls_verify" {
  description = "Skip TLS verification for Omni endpoint and Kubernetes proxy"
  type        = bool
  default     = false
}
