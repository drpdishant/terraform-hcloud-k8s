locals {
  effective_vswitch_id = var.use_vswitch ? (var.vswitch_id > 0 ? var.vswitch_id : hetznerrobot_vswitch.this[0].id) : 0
  vswitch_gateway      = cidrhost(var.vswitch_subnet_cidr, 1)

  storage_volume_docs = {
    for name, s in var.robot_servers : name => compact(concat(
      (s.ephemeral_max_size != "" ? s.ephemeral_max_size : var.ephemeral_max_size) != "" ? [
        yamlencode({
          apiVersion = "v1alpha1"
          kind       = "VolumeConfig"
          name       = "EPHEMERAL"
          provisioning = {
            diskSelector = {
              match = "system_disk"
            }
            minSize = s.ephemeral_min_size != "" ? s.ephemeral_min_size : var.ephemeral_min_size
            maxSize = s.ephemeral_max_size != "" ? s.ephemeral_max_size : var.ephemeral_max_size
          }
        })
      ] : [],
      [
        for uv in(length(s.user_volumes) > 0 ? s.user_volumes : var.user_volumes) : yamlencode(merge(
          {
            apiVersion = "v1alpha1"
            kind       = "UserVolumeConfig"
            name       = uv.name
            provisioning = merge(
              {
                diskSelector = {
                  match = uv.disk_selector
                }
                grow = uv.grow
              },
              uv.min_size != "" ? { minSize = uv.min_size } : {},
              uv.max_size != "" ? { maxSize = uv.max_size } : {}
            )
            filesystem = {
              type = uv.filesystem_type
            }
          },
          uv.encryption != null ? {
            encryption = merge(
              {
                provider = uv.encryption.provider
                keys = length(uv.encryption.keys) > 0 ? [
                  for k in uv.encryption.keys : merge(
                    { slot = k.slot },
                    k.node_id ? { nodeID = {} } : {},
                    k.tpm ? {
                      tpm = k.tpm_check_secureboot_status != null ? {
                        checkSecurebootStatusOnEnroll = k.tpm_check_secureboot_status
                      } : {}
                    } : {},
                    k.static_passphrase != "" ? {
                      static = { passphrase = k.static_passphrase }
                    } : {},
                    k.kms_endpoint != "" ? {
                      kms = { endpoint = k.kms_endpoint }
                    } : {}
                  )
                ] : [{ slot = 0, nodeID = {} }]
              },
              uv.encryption.cipher != "" ? { cipher = uv.encryption.cipher } : {},
              uv.encryption.block_size != null ? { blockSize = uv.encryption.block_size } : {},
              length(uv.encryption.options) > 0 ? { options = uv.encryption.options } : {}
            )
          } : {}
        ))
      ]
    ))
  }

  server_metadata = {
    for name, s in var.robot_servers : name => {
      server_number = s.server_number
      public_ip     = s.public_ip
      private_ip    = s.private_ip != "" ? (strcontains(s.private_ip, "/") ? s.private_ip : "${s.private_ip}/24") : ""
      interface     = s.interface
      target_disk   = s.target_disk
      wipe_disks    = s.wipe_disks
      labels        = merge(s.labels, { "hcloud/node-group" = "robot-${name}" })
      talos_taints = {
        for t in s.taints :
        (strcontains(t, "=") ? split("=", t)[0] : split(":", t)[0]) =>
        (strcontains(t, "=") ? join("=", slice(split("=", t), 1, length(split("=", t)))) : split(":", t)[1])
      }
    }
  }
}

resource "hetznerrobot_ssh_key" "robot" {
  name = "${var.cluster_prefix}-robot-key"
  data = var.ssh_public_key
}

resource "hetznerrobot_vswitch" "this" {
  count = var.use_vswitch && var.vswitch_id == 0 ? 1 : 0

  name              = "${var.cluster_prefix}-vswitch"
  vlan              = var.vswitch_vlan
  servers           = [for s in var.robot_servers : s.server_number]
  cancellation_date = "now"
}

resource "hcloud_network_subnet" "robot_vswitch" {
  count = var.use_vswitch ? 1 : 0

  network_id   = var.k8s_network_id
  type         = "vswitch"
  network_zone = "eu-central"
  ip_range     = var.vswitch_subnet_cidr
  vswitch_id   = local.effective_vswitch_id

  depends_on = [hetznerrobot_vswitch.this]
}

resource "hetznerrobot_boot_rescue" "this" {
  for_each = var.robot_servers

  server_number   = each.value.server_number
  os              = "linux"
  authorized_keys = [hetznerrobot_ssh_key.robot.fingerprint]
}

resource "hetznerrobot_server_reset" "rescue" {
  for_each = var.robot_servers

  server_number = hetznerrobot_boot_rescue.this[each.key].server_number
  type          = "hw"
  triggers = {
    activation = hetznerrobot_boot_rescue.this[each.key].password
  }
}

# Wait for Rescue System SSH, flash bare-metal Talos raw image to target_disk, and reboot into maintenance mode
resource "null_resource" "flash_talos" {
  for_each = local.server_metadata

  triggers = {
    activation  = hetznerrobot_boot_rescue.this[each.key].password
    target_disk = each.value.target_disk
    wipe_disks  = join(",", each.value.wipe_disks)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      ROBOT_IP     = each.value.public_ip
      TARGET_DISK  = each.value.target_disk
      WIPE_DISKS   = join(" ", each.value.wipe_disks)
      IMAGE_URL    = "https://factory.talos.dev/image/${var.talos_schematic_id}/${var.talos_version}/metal-amd64.raw.zst"
      SSH_PRIV_KEY = var.ssh_private_key
    }
    command = replace(<<-EOT
      set -euo pipefail
      if ! command -v ssh >/dev/null 2>&1; then
        echo "ERROR: ssh binary not found in PATH" >&2
        exit 1
      fi
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT
      SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o IdentitiesOnly=yes -o BatchMode=yes"
      if [ -n "$SSH_PRIV_KEY" ]; then
        printf '%s\n' "$SSH_PRIV_KEY" > "$TMP_DIR/id_key"
        chmod 600 "$TMP_DIR/id_key"
        ssh-keygen -y -f "$TMP_DIR/id_key" >/dev/null
        SSH_OPTS="$SSH_OPTS -i $TMP_DIR/id_key"
      fi

      if timeout 3 bash -c "</dev/tcp/$ROBOT_IP/50000" 2>/dev/null; then
        echo "Talos API already reachable on $ROBOT_IP:50000, skipping Rescue flash."
        exit 0
      fi

      echo "Waiting for Rescue System SSH on $ROBOT_IP..."
      RESCUE_READY=false
      LAST_ERR=""
      for i in $(seq 1 90); do
        if LAST_ERR=$(ssh $SSH_OPTS "root@$ROBOT_IP" "grep -qi rescue /etc/motd 2>/dev/null || test -d /root/.oldroot" 2>&1); then
          RESCUE_READY=true
          break
        fi
        sleep 5
      done
      if [ "$RESCUE_READY" != "true" ]; then
        echo "ERROR: Timed out waiting for Hetzner Rescue System SSH on $ROBOT_IP: $LAST_ERR" >&2
        exit 1
      fi

      echo "Flashing Talos ($IMAGE_URL) to $TARGET_DISK on $ROBOT_IP..."
      ssh $SSH_OPTS "root@$ROBOT_IP" "set -euo pipefail; for d in $WIPE_DISKS; do wipefs -a \"\$d\" || true; dd if=/dev/zero of=\"\$d\" bs=1M count=16 conv=fsync 2>/dev/null || true; done; wipefs -a '$TARGET_DISK' || true; curl -sfL --retry 3 --retry-delay 5 '$IMAGE_URL' | zstdcat > '$TARGET_DISK'; sync"
      ssh $SSH_OPTS "root@$ROBOT_IP" "reboot" || true

      echo "Waiting for Talos maintenance API on $ROBOT_IP:50000..."
      TALOS_READY=false
      for i in $(seq 1 180); do
        if timeout 3 bash -c "</dev/tcp/$ROBOT_IP/50000" 2>/dev/null; then
          TALOS_READY=true
          break
        fi
        sleep 5
      done
      if [ "$TALOS_READY" != "true" ]; then
        echo "ERROR: Timed out waiting for Talos maintenance API on $ROBOT_IP:50000" >&2
        exit 1
      fi
    EOT
    , "\r", "")
  }

  depends_on = [hetznerrobot_server_reset.rescue]
}

data "talos_machine_configuration" "robot_worker" {
  for_each = var.use_omni ? {} : local.server_metadata

  cluster_name     = var.cluster_name
  machine_type     = "worker"
  cluster_endpoint = "https://${var.load_balancer_ip}:6443"
  machine_secrets  = var.talos_machine_secrets
  talos_version    = var.talos_version

  config_patches = concat([
    yamlencode(merge(
      {
        machine = merge(
          {
            time = {
              servers = [
                "ntp1.hetzner.de",
                "ntp2.hetzner.com",
                "ntp3.hetzner.net",
                "time.cloudflare.com"
              ]
            }
            sysctls = {
              "net.core.somaxconn"          = "65535"
              "net.core.netdev_max_backlog" = "4096"
            }
            network = merge(
              {
                interfaces = [
                  merge(
                    {
                      interface = each.value.interface
                      dhcp      = true
                    },
                    var.use_vswitch && each.value.private_ip != "" ? {
                      vlans = [
                        {
                          vlanId    = var.vswitch_vlan
                          mtu       = 1400
                          addresses = [each.value.private_ip]
                          routes = [
                            {
                              network = var.k8s_network_cidr
                              gateway = local.vswitch_gateway
                            }
                          ]
                        }
                      ]
                    } : {}
                  )
                ]
              },
              var.enable_kubespan ? {
                kubespan = {
                  enabled                     = true
                  mtu                         = var.kubespan_mtu
                  advertiseKubernetesNetworks = var.kubespan_advertise_kubernetes_networks
                }
              } : {}
            )
          },
          try(each.value.labels["accelerator"], "") == "nvidia" ? {
            kernel = {
              modules = [
                { name = "nvidia" },
                { name = "nvidia_uvm" },
                { name = "nvidia_drm" },
                { name = "nvidia_modeset" },
              ]
            }
          } : {}
        )
      },
      var.enable_hcloud_ccm ? {
        cluster = {
          externalCloudProvider = {
            enabled = true
          }
        }
      } : {}
    )),
    yamlencode(merge(
      merge(
        {
          apiVersion = "v1alpha1"
          kind       = "KubeNodeConfig"
        },
        var.use_vswitch ? {
          nodeIP = {
            validSubnets = [var.vswitch_subnet_cidr]
          }
        } : {}
      ),
      length(each.value.labels) > 0 ? { labels = each.value.labels } : {},
      length(each.value.talos_taints) > 0 ? { taints = each.value.talos_taints } : {}
    )),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "ResolverConfig"
      hostDNS = {
        enabled              = true
        forwardKubeDNSToHost = true
        resolveMemberNames   = true
      }
    })
  ], local.storage_volume_docs[each.key])
}

locals {
  worker_config = {
    for name, cfg in data.talos_machine_configuration.robot_worker : name => join("\n---\n", [
      join("\n---\n", [
        for doc in split("\n---\n", cfg.machine_configuration) :
        doc if !strcontains(doc, "kind: KubeFlannelCNIConfig") && !strcontains(doc, "kind: KubeProxyConfig") && !strcontains(doc, "kind: HostnameConfig")
      ]),
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        auto       = "off"
        hostname   = "${var.cluster_prefix}-robot-${name}"
      })
    ])
  }
}

resource "talos_machine_configuration_apply" "this" {
  for_each = var.use_omni ? {} : local.server_metadata

  client_configuration        = var.talos_client_configuration
  machine_configuration_input = local.worker_config[each.key]
  node                        = each.value.public_ip
  endpoint                    = each.value.public_ip
  apply_mode                  = "auto"

  depends_on = [
    null_resource.flash_talos,
    hcloud_network_subnet.robot_vswitch
  ]
}

locals {
  omni_robot_join_config = {
    for name, s in local.server_metadata : name => join("\n---\n", compact(concat([
      var.use_omni ? lookup(var.omni_join_configs, name, "") : "",
      var.use_omni ? yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        auto       = "off"
        hostname   = "${var.cluster_prefix}-robot-${name}"
      }) : "",
      var.use_omni && var.use_vswitch && s.private_ip != "" ? yamlencode({
        machine = {
          time = {
            servers = [
              "ntp1.hetzner.de",
              "ntp2.hetzner.com",
              "ntp3.hetzner.net",
              "time.cloudflare.com"
            ]
          }
          network = {
            interfaces = [
              {
                interface = s.interface
                dhcp      = true
                vlans = [
                  {
                    vlanId    = var.vswitch_vlan
                    mtu       = 1400
                    addresses = [s.private_ip]
                    routes = [
                      {
                        network = var.k8s_network_cidr
                        gateway = local.vswitch_gateway
                      }
                    ]
                  }
                ]
              }
            ]
          }
        }
      }) : "",
      var.use_omni ? yamlencode(merge(
        merge(
          {
            apiVersion = "v1alpha1"
            kind       = "KubeNodeConfig"
          },
          var.use_vswitch ? {
            nodeIP = {
              validSubnets = [var.vswitch_subnet_cidr]
            }
          } : {}
        ),
        length(s.labels) > 0 ? { labels = s.labels } : {},
        length(s.talos_taints) > 0 ? { taints = s.talos_taints } : {}
      )) : "",
    ], var.use_omni ? local.storage_volume_docs[name] : [])))
  }
}

# Apply Omni SideroLink join configuration in maintenance mode for Omni-managed Robot servers
resource "null_resource" "apply_omni_join_config" {
  for_each = var.use_omni ? local.server_metadata : {}

  triggers = {
    activation      = hetznerrobot_boot_rescue.this[each.key].password
    join_config_sha = sha256(local.omni_robot_join_config[each.key])
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      ROBOT_IP        = each.value.public_ip
      TALOS_VERSION   = var.talos_version
      JOIN_CONFIG_B64 = base64encode(local.omni_robot_join_config[each.key])
    }
    command = replace(<<-EOT
      set -euo pipefail
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT

      if command -v talosctl >/dev/null 2>&1; then
        TALOSCTL=$(command -v talosctl)
      else
        ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
        curl -sfL "https://github.com/siderolabs/talos/releases/download/$TALOS_VERSION/talosctl-linux-$ARCH" -o "$TMP_DIR/talosctl"
        chmod +x "$TMP_DIR/talosctl"
        TALOSCTL="$TMP_DIR/talosctl"
      fi

      printf '%s' "$JOIN_CONFIG_B64" | base64 -d > "$TMP_DIR/join-config.yaml"

      echo "Waiting for Talos maintenance API on $ROBOT_IP:50000..."
      for i in $(seq 1 180); do
        if timeout 3 bash -c "</dev/tcp/$ROBOT_IP/50000" 2>/dev/null; then
          break
        fi
        sleep 5
      done

      VER_OUT=$($TALOSCTL --nodes "$ROBOT_IP" --endpoints "$ROBOT_IP" version --insecure 2>&1 || true)
      if echo "$VER_OUT" | grep -qE "tls: certificate required|tls: bad certificate"; then
        echo "Talos node $ROBOT_IP already configured (mTLS active), skipping insecure join-config apply."
        exit 0
      fi

      $TALOSCTL apply-config --insecure --nodes "$ROBOT_IP" --endpoints "$ROBOT_IP" --file "$TMP_DIR/join-config.yaml"
    EOT
    , "\r", "")
  }

  depends_on = [
    null_resource.flash_talos,
    hcloud_network_subnet.robot_vswitch
  ]
}

# In-place Talos OS upgrade for Robot bare-metal workers when talos_version or talos_schematic_id changes
resource "null_resource" "upgrade_talos" {
  for_each = var.use_omni ? {} : local.server_metadata

  triggers = {
    talos_version      = var.talos_version
    talos_schematic_id = var.talos_schematic_id
    server_number      = tostring(each.value.server_number)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      TALOS_VERSION = var.talos_version
      SCHEMATIC_ID  = var.talos_schematic_id
      ROBOT_IP      = each.value.public_ip
      TALOSCONFIG   = var.talos_config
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

      CURRENT_VER=$($TALOSCTL --talosconfig "$TC" --nodes "$ROBOT_IP" --endpoints "$ROBOT_IP" version --short 2>/dev/null | awk '/Tag:/ {print $2}' | tail -n1 || true)
      if [ "$CURRENT_VER" = "$TALOS_VERSION" ]; then
        echo "Robot Talos node $ROBOT_IP already on $TALOS_VERSION, skipping."
        exit 0
      fi

      echo "Upgrading Robot Talos node $ROBOT_IP ($CURRENT_VER -> $TALOS_VERSION) in-place..."
      $TALOSCTL --talosconfig "$TC" --nodes "$ROBOT_IP" --endpoints "$ROBOT_IP" upgrade \
        --image "factory.talos.dev/installer/$SCHEMATIC_ID:$TALOS_VERSION" \
        --preserve --wait
    EOT
    , "\r", "")
  }

  depends_on = [talos_machine_configuration_apply.this]
}
