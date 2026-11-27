# Configuration: Omni-Only Management Plane (No Kubernetes Cluster Nodes)
# Use this when clusters will be created/managed by a separate Terraform stack or manually via Omni.

cluster_name       = "omni-mgmt"
location           = "fsn1"
omni_only          = true
omni_server_type   = "cx23"
omni_volume_size   = 20
omni_auth_provider = "dex"
omni_admin_email   = "admin@omni.internal"
# omni_domain      = "omni.example.com"

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
