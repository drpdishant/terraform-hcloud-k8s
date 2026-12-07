# Bootstrap standalone Talos cluster and retrieve talosconfig/kubeconfig when Omni is disabled
resource "talos_machine_bootstrap" "this" {
  count = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? 1 : 0

  node                 = hcloud_server.k8s_server[0].ipv4_address
  endpoint             = hcloud_load_balancer.k8s_lb[0].ipv4
  client_configuration = module.talos[0].client_configuration

  depends_on = [
    hcloud_load_balancer_target.k8s_lb_target,
    module.talos
  ]
}

data "talos_client_configuration" "this" {
  count = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? 1 : 0

  cluster_name         = var.cluster_name
  client_configuration = module.talos[0].client_configuration
  endpoints            = [hcloud_load_balancer.k8s_lb[0].ipv4]
  nodes                = concat(hcloud_server.k8s_server[*].ipv4_address, [for w in hcloud_server.k8s_worker : w.ipv4_address])
}

resource "talos_cluster_kubeconfig" "this" {
  count = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? 1 : 0

  node                 = hcloud_server.k8s_server[0].ipv4_address
  endpoint             = hcloud_load_balancer.k8s_lb[0].ipv4
  client_configuration = module.talos[0].client_configuration

  depends_on = [talos_machine_bootstrap.this]
}

# In-place sequential Talos OS upgrade for control planes and static cloud workers when talos_version/talos_schematic_id changes
resource "null_resource" "talos_upgrade" {
  count = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? 1 : 0

  triggers = {
    talos_version      = var.talos_version
    talos_schematic_id = var.talos_schematic_id
    server_ids         = join(",", concat(hcloud_server.k8s_server[*].id, [for w in hcloud_server.k8s_worker : w.id]))
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      TALOS_VERSION = var.talos_version
      SCHEMATIC_ID  = var.talos_schematic_id
      LB_IP         = hcloud_load_balancer.k8s_lb[0].ipv4
      NODE_IPS      = join(" ", concat(hcloud_server.k8s_server[*].ipv4_address, [for w in hcloud_server.k8s_worker : (var.enable_nat_gateway ? tolist(w.network)[0].ip : w.ipv4_address)]))
      TALOSCONFIG   = data.talos_client_configuration.this[0].talos_config
    }
    command = replace(<<-EOT
      set -euo pipefail
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT

      TC="$TMP_DIR/talosconfig"
      printf '%s\n' "$TALOSCONFIG" > "$TC"
      chmod 600 "$TC"

      if command -v talosctl >/dev/null 2>&1; then
        TALOSCTL=$(command -v talosctl)
      else
        ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
        curl -sfL "https://github.com/siderolabs/talos/releases/download/$TALOS_VERSION/talosctl-linux-$ARCH" -o "$TMP_DIR/talosctl"
        chmod +x "$TMP_DIR/talosctl"
        TALOSCTL="$TMP_DIR/talosctl"
      fi

      INSTALLER_IMG="factory.talos.dev/installer/$SCHEMATIC_ID:$TALOS_VERSION"
      for ip in $NODE_IPS; do
        CURRENT_VER=$($TALOSCTL --talosconfig "$TC" --nodes "$ip" --endpoints "$LB_IP" version --short 2>/dev/null | awk '/Tag:/ {print $2}' | tail -n1 || true)
        if [ "$CURRENT_VER" = "$TALOS_VERSION" ]; then
          echo "Talos node $ip already on $TALOS_VERSION, skipping."
          continue
        fi
        echo "Upgrading Talos node $ip ($CURRENT_VER -> $TALOS_VERSION) in-place..."
        $TALOSCTL --talosconfig "$TC" --nodes "$ip" --endpoints "$LB_IP" upgrade --image "$INSTALLER_IMG" --preserve --wait
      done
    EOT
    , "\r", "")
  }

  depends_on = [
    talos_cluster_kubeconfig.this,
    hcloud_server.k8s_worker
  ]
}
