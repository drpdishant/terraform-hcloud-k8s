# Test Configuration: K3s Multi-Node with External PostgreSQL Datastore
# Distribution: K3s
# Datastore: Dedicated PostgreSQL HA server with 10GB persistent Hetzner Cloud Volume
# Use case: Multi-node control plane with external datastore state persistence

cluster_name          = "test-k3s-ext"
location              = "nbg1"
server_type           = "cx23"
k8s_distro            = "k3s"
server_count          = 2
datastore_mode        = "external"
datastore_type        = "cx23"
datastore_volume_size = 10
k8s_version           = "v1.36.2+k3s1"
flannel_backend       = "wireguard-native"

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
