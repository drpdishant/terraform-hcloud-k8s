#!/usr/bin/env bash
# ==============================================================================
# run-test.sh - Master Test Orchestrator for Kubernetes Cluster Validation
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

DISTRO="k3s"
CONFIG_FILE=""
ACTION="plan" # plan, apply, validate, destroy, full
AUTO_APPROVE=false
KEEP_ON_FAIL=false
SKIP_WORKLOAD=false
CUSTOM_TOKEN=""
TIMEOUT=360
ALL_DISTROS=false

usage() {
  cat <<EOF
${BOLD}Hetzner Kubernetes Infrastructure Test Orchestrator${NC}

Usage: $(basename "$0") [OPTIONS]

${BOLD}Distribution / Scenario:${NC}
  -d, --distro NAME         Kubernetes distribution / scenario:
                            - k3s               (K3s single-node embedded SQLite)
                            - k3s-external-db   (K3s multi-node with PostgreSQL datastore)
                            - rke2              (RKE2 3-node HA production cluster)
                            - talos             (Talos Linux 3-node HA cluster)
                            - talos-omni        (Talos Linux HA + Sidero Omni Platform)
  --all                     Run tests across all supported distributions sequentially

${BOLD}Execution Action:${NC}
  -p, --plan                Dry-run / plan only (runs terraform validate & plan) [Default]
  -a, --apply               Deploy infrastructure & execute validation checks
  -v, --validate-only       Execute validation checks against currently running cluster
      --full                Run full end-to-end lifecycle: plan -> apply -> validate -> destroy
      --destroy             Destroy deployed infrastructure using the specified config

${BOLD}Options:${NC}
  -c, --config PATH         Custom path to .tfvars file (defaults to tests/configs/<distro>.tfvars)
  -t, --token TOKEN         Hetzner Cloud API token (or set TF_VAR_hcloud_token)
  -y, --auto-approve        Skip interactive confirmation prompts for terraform apply/destroy
      --timeout SECONDS     Readiness timeout in seconds (Default: 360)
      --keep                Do not destroy infrastructure on test failure (for debugging)
      --skip-workload       Skip creating and verifying in-cluster smoke test workload
  -h, --help                Show this help message

${BOLD}Examples:${NC}
  # Dry-run plan for K3s:
  $(basename "$0") --distro k3s --plan

  # Dry-run plan across all distros:
  $(basename "$0") --all --plan

  # Provision and validate an RKE2 HA cluster:
  TF_VAR_hcloud_token="<TOKEN>" $(basename "$0") --distro rke2 --apply

  # Full lifecycle with automatic teardown:
  TF_VAR_hcloud_token="<TOKEN>" $(basename "$0") --distro talos-omni --full --auto-approve

  # Validate an already running K3s cluster:
  $(basename "$0") --distro k3s --validate-only
EOF
  exit 0
}

# Parse Command-Line Arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--distro)
      DISTRO="$2"
      shift 2
      ;;
    --all)
      ALL_DISTROS=true
      shift
      ;;
    -c|--config)
      CONFIG_FILE="$2"
      shift 2
      ;;
    -p|--plan)
      ACTION="plan"
      shift
      ;;
    -a|--apply)
      ACTION="apply"
      shift
      ;;
    -v|--validate-only)
      ACTION="validate"
      shift
      ;;
    --full)
      ACTION="full"
      shift
      ;;
    --destroy)
      ACTION="destroy"
      shift
      ;;
    -t|--token)
      CUSTOM_TOKEN="$2"
      shift 2
      ;;
    -y|--auto-approve)
      AUTO_APPROVE=true
      shift
      ;;
    --keep)
      KEEP_ON_FAIL=true
      shift
      ;;
    --skip-workload)
      SKIP_WORKLOAD=true
      shift
      ;;
    --timeout)
      TIMEOUT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      log_error "Unknown option: $1"
      usage
      ;;
  esac
done

setup_tmp_dir

# Handle token resolution
resolve_token() {
  if [ -n "$CUSTOM_TOKEN" ]; then
    export TF_VAR_hcloud_token="$CUSTOM_TOKEN"
  elif [ -n "${TF_VAR_hcloud_token:-}" ]; then
    : # Already set
  elif [ -n "${HCLOUD_TOKEN:-}" ]; then
    export TF_VAR_hcloud_token="$HCLOUD_TOKEN"
  elif [ "$ACTION" == "plan" ]; then
    log_info "No Hetzner API token detected. Using a mock 64-char token for dry-run planning."
    export TF_VAR_hcloud_token="0000000000000000000000000000000000000000000000000000000000000000"
  else
    log_error "Hetzner Cloud API token is required for '$ACTION'."
    log_error "Export TF_VAR_hcloud_token or pass via --token <TOKEN>."
    exit 1
  fi
}

resolve_config_file() {
  local target_distro="$1"
  if [ -n "$CONFIG_FILE" ]; then
    echo "$CONFIG_FILE"
  else
    local default_cfg="${TESTS_DIR}/configs/${target_distro}.tfvars"
    if [ -f "$default_cfg" ]; then
      echo "$default_cfg"
    else
      log_error "Default configuration file not found: ${default_cfg}"
      exit 1
    fi
  fi
}

run_single_distro_test() {
  local target_distro="$1"
  local cfg_file
  cfg_file=$(resolve_config_file "$target_distro")

  echo ""
  echo -e "${BOLD}${CYAN}========================================================================${NC}"
  echo -e "${BOLD}${CYAN}  TEST SUITE: ${target_distro^^}  |  ACTION: ${ACTION^^}${NC}"
  echo -e "${BOLD}${CYAN}  CONFIG:     ${cfg_file}${NC}"
  echo -e "${BOLD}${CYAN}========================================================================${NC}"

  check_prerequisites "$target_distro"
  resolve_token

  cd "${PROJECT_ROOT}"

  # Step: Terraform Validate & Formatting Check
  log_step "Step 1: Terraform Validation & Code Quality"
  terraform fmt -check || log_warn "Some Terraform files are not formatted (run 'terraform fmt')"
  terraform validate
  log_success "Terraform configuration is valid"

  # Step: Plan
  if [[ "$ACTION" =~ ^(plan|apply|full)$ ]]; then
    log_step "Step 2: Generating Terraform Execution Plan"
    terraform plan -var-file="$cfg_file" -out="${TMP_DIR}/tfplan-${target_distro}"
    log_success "Terraform plan succeeded"

    if [ "$ACTION" == "plan" ]; then
      echo ""
      log_success "Dry-run plan validation passed for ${target_distro^^}!"
      return 0
    fi
  fi

  # Step: Destroy Action
  if [ "$ACTION" == "destroy" ]; then
    log_step "Destroying Infrastructure for ${target_distro}"
    local destroy_args=("-var-file=${cfg_file}")
    if [ "$AUTO_APPROVE" = true ]; then
      destroy_args+=("-auto-approve")
    fi
    terraform destroy "${destroy_args[@]}"
    log_success "Infrastructure destroyed successfully."
    return 0
  fi

  # Step: Apply
  if [[ "$ACTION" =~ ^(apply|full)$ ]]; then
    log_step "Step 3: Provisioning Infrastructure on Hetzner Cloud"

    # Setup cleanup trap if full lifecycle requested
    if [ "$ACTION" == "full" ]; then
      CLEANUP_CFG_FILE="$cfg_file"
      cleanup_on_exit() {
        if [ "$KEEP_ON_FAIL" = true ]; then
          log_warn "--keep flag set; preserving infrastructure for diagnosis."
        else
          log_step "Teardown: Running terraform destroy"
          cd "${PROJECT_ROOT}"
          terraform destroy -var-file="${CLEANUP_CFG_FILE}" -auto-approve || log_error "Teardown destroy failed."
        fi
      }
      trap cleanup_on_exit EXIT
    fi

    # Saved plan files are applied directly without -auto-approve (flags after positional plan path fail)
    terraform apply "${TMP_DIR}/tfplan-${target_distro}"
    log_success "Terraform apply completed"
  fi

  # Step: Distro-specific Validation
  log_step "Step 4: Executing Distro-Specific Validation Checks"
  local base_distro="$target_distro"
  if [[ "$target_distro" =~ ^k3s ]]; then
    base_distro="k3s"
  elif [[ "$target_distro" =~ ^rke2 ]]; then
    base_distro="rke2"
  elif [[ "$target_distro" =~ ^talos ]]; then
    base_distro="talos"
  fi

  local validator="${SCRIPT_DIR}/validate-${base_distro}.sh"
  if [ -f "$validator" ]; then
    "$validator"
    log_success "Validation passed for ${target_distro^^}"
  else
    log_error "Validator script not found: ${validator}"
    exit 1
  fi

  # Step: Automatic Teardown for Full Action
  if [ "$ACTION" == "full" ]; then
    log_step "Step 5: Full Lifecycle Teardown"
    terraform destroy -var-file="$cfg_file" -auto-approve
    trap - EXIT
    log_success "Full lifecycle test completed successfully for ${target_distro^^}!"
  fi
}

# Main Execution Flow
if [ "$ALL_DISTROS" = true ]; then
  DISTRO_LIST=("k3s" "k3s-external-db" "rke2" "talos" "talos-omni")
  TOTAL=${#DISTRO_LIST[@]}
  PASSED_COUNT=0
  FAILED_LIST=()

  for d in "${DISTRO_LIST[@]}"; do
    if run_single_distro_test "$d"; then
      PASSED_COUNT=$((PASSED_COUNT + 1))
    else
      FAILED_LIST+=("$d")
    fi
  done

  echo ""
  echo -e "${BOLD}========================================================================${NC}"
  echo -e "${BOLD}  ALL DISTROS TEST SUMMARY${NC}"
  echo -e "${BOLD}========================================================================${NC}"
  echo -e "  Total Scenarios: ${TOTAL}"
  echo -e "  Passed:          ${GREEN}${PASSED_COUNT}${NC}"
  echo -e "  Failed:          $([ ${#FAILED_LIST[@]} -eq 0 ] && echo -e "${GREEN}0${NC}" || echo -e "${RED}${FAILED_LIST[*]}${NC}")"
  echo -e "${BOLD}========================================================================${NC}"

  if [ ${#FAILED_LIST[@]} -gt 0 ]; then
    exit 1
  fi
else
  run_single_distro_test "$DISTRO"
fi
