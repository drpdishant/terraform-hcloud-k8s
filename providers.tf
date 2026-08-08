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
  }
}

provider "hcloud" {
  token = var.hcloud_token
}
