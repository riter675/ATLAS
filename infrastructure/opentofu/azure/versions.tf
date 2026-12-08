# ATLAS — Azure extension (prepared, NOT applied). See docs/cloud/AZURE_EXTENSION.md.
terraform {
  required_version = ">= 1.13.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16" # exact build and hashes pinned in .terraform.lock.hcl
    }
  }

  # Local state by default: nothing is shared before someone decides to deploy.
  # For a team, use an azurerm backend in a separate, locked-down storage account
  # (see docs/cloud/AZURE_EXTENSION.md §6).
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  # Authentication comes from the caller: `az login` for a person, or OIDC
  # (ARM_USE_OIDC=true) in GitHub Actions. No secret is configured here.
}
