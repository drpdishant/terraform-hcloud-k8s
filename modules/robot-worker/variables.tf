variable "cluster_prefix" {
  description = "Unique cluster prefix for naming Robot resources"
  type        = string
}

variable "cluster_name" {
  description = "Kubernetes cluster name"
  type        = string
}

variable "k8s_network_id" {
  description = "Hetzner Cloud private network ID to bridge with the Robot vSwitch"
  type        = string
}

variable "k8s_network_cidr" {
  description = "Hetzner Cloud private network CIDR (e.g., 10.0.0.0/16)"
  type        = string
}

variable "vswitch_id" {
  description = "Existing Hetzner Robot vSwitch ID (0 to create a new vSwitch)"
  type        = number
  default     = 0
}

variable "vswitch_vlan" {
  description = "VLAN ID for the Robot vSwitch (4000-4091)"
  type        = number
  default     = 4000
}

variable "vswitch_subnet_cidr" {
  description = "Private subnet CIDR dedicated to the Robot vSwitch inside k8s_network_cidr"
  type        = string
  default     = "10.0.2.0/24"
}

variable "ssh_public_key" {
  description = "SSH public key authorized in Robot Rescue System"
  type        = string
}

variable "ssh_private_key" {
  description = "SSH private key PEM used to connect to Robot Rescue System and flash Talos"
  type        = string
  sensitive   = true
}

variable "load_balancer_ip" {
  description = "Public IP address of the Hetzner Load Balancer for Kubernetes API registration"
  type        = string
}

variable "talos_version" {
  description = "Talos Linux release version (e.g., v1.14.5)"
  type        = string
  default     = "v1.14.5"
}

variable "talos_schematic_id" {
  description = "Talos Image Factory schematic ID for bare-metal Robot servers (e.g., with NVIDIA extensions)"
  type        = string
}

variable "talos_machine_secrets" {
  description = "Talos machine secrets from module.talos (standalone Talos mode)"
  type        = any
  sensitive   = true
  default     = null
}

variable "talos_client_configuration" {
  description = "Talos client configuration from module.talos (standalone Talos mode)"
  type        = any
  sensitive   = true
  default     = null
}

variable "talos_config" {
  description = "Rendered talosctl YAML configuration for in-place Robot node upgrades (standalone Talos mode)"
  type        = string
  sensitive   = true
  default     = ""
}

variable "use_omni" {
  description = "Onboard Robot servers into Sidero Omni using omni_join_configs instead of standalone Talos config"
  type        = bool
  default     = false
}

variable "omni_join_configs" {
  description = "Map of Robot server name to rendered Omni SideroLink join configuration YAML"
  type        = map(string)
  sensitive   = true
  default     = {}
}

variable "enable_hcloud_ccm" {
  description = "Align externalCloudProvider setting with the Talos control plane"
  type        = bool
  default     = true
}

variable "use_vswitch" {
  description = "Bridge Robot servers into hcloud_network via vSwitch. Set false when using KubeSpan over public IPs."
  type        = bool
  default     = true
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

variable "ephemeral_min_size" {
  description = "Default minimum size for the Talos EPHEMERAL partition on target_disk when ephemeral_max_size is set"
  type        = string
  default     = "20GiB"
}

variable "ephemeral_max_size" {
  description = "Default maximum size for the Talos EPHEMERAL partition on target_disk across Robot servers (empty leaves EPHEMERAL uncapped)"
  type        = string
  default     = ""
}

variable "user_volumes" {
  description = "Default list of Talos UserVolumeConfig definitions applied to Robot servers unless overridden per server in robot_servers"
  type = list(object({
    name            = string
    disk_selector   = string
    min_size        = optional(string, "")
    max_size        = optional(string, "")
    grow            = optional(bool, true)
    filesystem_type = optional(string, "xfs")
    encryption = optional(object({
      provider   = optional(string, "luks2")
      cipher     = optional(string, "")
      block_size = optional(number, null)
      options    = optional(list(string), [])
      keys = optional(list(object({
        slot                        = optional(number, 0)
        node_id                     = optional(bool, false)
        tpm                         = optional(bool, false)
        tpm_check_secureboot_status = optional(bool, null)
        static_passphrase           = optional(string, "")
        kms_endpoint                = optional(string, "")
      })), [])
    }), null)
  }))
  default = []
}

variable "robot_servers" {
  description = "Map of Hetzner Robot dedicated servers to onboard onto the Talos cluster"
  type = map(object({
    server_number      = number
    public_ip          = string
    private_ip         = optional(string, "")
    interface          = optional(string, "eth0")
    target_disk        = optional(string, "/dev/nvme0n1")
    wipe_disks         = optional(list(string), [])
    labels             = optional(map(string), { workload = "llm", accelerator = "nvidia" })
    taints             = optional(list(string), ["nvidia.com/gpu=present:NoSchedule"])
    ephemeral_min_size = optional(string, "")
    ephemeral_max_size = optional(string, "")
    user_volumes = optional(list(object({
      name            = string
      disk_selector   = string
      min_size        = optional(string, "")
      max_size        = optional(string, "")
      grow            = optional(bool, true)
      filesystem_type = optional(string, "xfs")
      encryption = optional(object({
        provider   = optional(string, "luks2")
        cipher     = optional(string, "")
        block_size = optional(number, null)
        options    = optional(list(string), [])
        keys = optional(list(object({
          slot                        = optional(number, 0)
          node_id                     = optional(bool, false)
          tpm                         = optional(bool, false)
          tpm_check_secureboot_status = optional(bool, null)
          static_passphrase           = optional(string, "")
          kms_endpoint                = optional(string, "")
        })), [])
      }), null)
    })), [])
  }))
}
