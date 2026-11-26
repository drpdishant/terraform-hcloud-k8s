# Test Configuration: RKE2 HA Control Plane + Karpenter Hetzner Autoscaler
# Distribution: RKE2 (Cilium CNI, Embedded etcd HA Quorum, server_count >= 3)
# Autoscaler: karpenter-provider-hetzner (HCloudNodeClass + NodePool)

cluster_name               = "test-rke2"
location                   = "fsn1"
server_type                = "cx23"
k8s_distro                 = "rke2"
server_count               = 3
datastore_mode             = "embedded"
k8s_data_volume_size       = 10
k8s_version                = "v1.30.3+rke2r1"
flannel_backend            = "wireguard-native"
enable_worker_autoscaler   = true
enable_nat_gateway         = true
worker_autoscaler_provider = "karpenter"
karpenter_version          = "v3.1.0"

worker_groups = {
  general = {
    count       = 0
    min_count   = 0
    max_count   = 3
    node_type   = "cx23"
    volume_size = 10
    labels      = { role = "general", tier = "app" }
    taints      = []
  }
  compute = {
    count       = 0
    min_count   = 0
    max_count   = 2
    node_type   = "cx23"
    volume_size = 0
    labels      = { role = "compute" }
    taints      = ["dedicated=compute:NoExecute"]
  }
}

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
