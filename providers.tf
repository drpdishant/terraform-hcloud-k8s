terraform {
  required_version = ">= 1.5.0"

  # HCP Terraform / Terraform Cloud Backend (Uncomment and set your organization & workspace)
  # cloud {
  #   organization = "your-hcp-organization"
  #
  #   workspaces {
  #     name = "lab-infra"
  #   }
  # }

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.45"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
    imager = {
      source  = "hcloud-talos/imager"
      version = "~> 1.0"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "~> 0.12"
    }
    hetznerrobot = {
      source  = "kirchdev/hetznerrobot"
      version = "~> 0.1"
    }
    omni = {
      source  = "siderolabs/omni"
      version = "~> 0.1.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.12"
    }
  }
}

provider "helm" {}

provider "hcloud" {
  token = var.hcloud_token
}

provider "imager" {
  token = var.hcloud_token
}

provider "hetznerrobot" {
  username = var.enable_robot_workers ? (var.robot_username != "" ? var.robot_username : null) : "unused"
  password = var.enable_robot_workers ? (var.robot_password != "" ? var.robot_password : null) : "unused"
}

provider "omni" {
  endpoint                 = local.use_omni_provider && var.omni_endpoint != "" ? local.omni_provider_endpoint : "https://unused.invalid"
  service_account_key      = local.use_omni_provider ? var.omni_service_account_key : "unused"
  insecure_skip_tls_verify = var.omni_insecure_skip_tls_verify
}
