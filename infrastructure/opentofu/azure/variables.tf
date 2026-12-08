variable "subscription_id" {
  description = "Azure subscription that will own the resources. No default: deploying is a deliberate act."
  type        = string
  validation {
    condition     = can(regex("^[0-9a-fA-F-]{36}$", var.subscription_id))
    error_message = "subscription_id must be a subscription GUID."
  }
}

variable "location" {
  description = "Azure region. West Europe is the default for a France-based owner (latency, data residency)."
  type        = string
  default     = "westeurope"
}

variable "name_prefix" {
  description = "Prefix for resource names (lowercase letters and digits, 3-12 characters)."
  type        = string
  default     = "atlas"
  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.name_prefix))
    error_message = "name_prefix must be 3-12 lowercase letters or digits (ACR names allow no dashes)."
  }
}

variable "github_oidc_subject" {
  description = <<-EOT
    Exact `sub` claim of the GitHub Actions job allowed to push, for the `release` environment.
    Repositories created after 2026-07-15 use the immutable format with numeric IDs:
      repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:release
    Older repositories: repo:OWNER/REPO:environment:release
    Copy it from a real token or from the repository's OIDC settings; do not guess it.
  EOT
  type        = string
  validation {
    # Exact match only: Azure compares the subject literally, so wildcards could never match.
    condition     = can(regex("^repo:[A-Za-z0-9_.-]+(@[0-9]+)?/[A-Za-z0-9_.-]+(@[0-9]+)?:environment:release$", var.github_oidc_subject))
    error_message = "github_oidc_subject must be repo:<owner>/<repo>:environment:release (either subject format)."
  }
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    project    = "atlas"
    managed-by = "opentofu"
    purpose    = "supply-chain-demo"
  }
}
