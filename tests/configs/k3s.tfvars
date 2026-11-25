# Test Configuration: K3s Single-Node Cluster (Embedded SQLite)
# Distribution: K3s
# Datastore: Embedded SQLite on 10GB persistent Hetzner Cloud Volume
# Use case: Dev/test single-node control plane with persistence and WireGuard CNI

cluster_name         = "test-k3s"
location             = "nbg1"
server_type          = "cx23"
k8s_distro           = "k3s"
server_count         = 1
datastore_mode       = "embedded"
k8s_data_volume_size = 10
k8s_version          = "v1.36.2+k3s1"
flannel_backend      = "wireguard-native"

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
