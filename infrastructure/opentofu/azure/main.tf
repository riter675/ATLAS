# What this creates, and only this (cost and permissions: docs/cloud/AZURE_EXTENSION.md):
#   1 resource group
#   1 container registry, Basic tier, no admin user, no anonymous pull
#   1 user-assigned managed identity for the GitHub `release` environment
#   1 federated credential: GitHub OIDC tokens of that environment only, no client secret
#   1 role assignment: AcrPush on that registry only (least privilege)
# Not created: any cluster or compute (see AZURE_EXTENSION.md §7).

resource "azurerm_resource_group" "atlas" {
  name     = "rg-${var.name_prefix}-supply-chain"
  location = var.location
  tags     = var.tags
}

resource "azurerm_container_registry" "atlas" {
  name                = "${var.name_prefix}registry${substr(md5(var.subscription_id), 0, 6)}"
  resource_group_name = azurerm_resource_group.atlas.name
  location            = azurerm_resource_group.atlas.location
  sku                 = "Basic"
  admin_enabled       = false # identities only; the shared admin password stays off
  tags                = var.tags
}

resource "azurerm_user_assigned_identity" "github_release" {
  name                = "id-${var.name_prefix}-github-release"
  resource_group_name = azurerm_resource_group.atlas.name
  location            = azurerm_resource_group.atlas.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "github_release" {
  name                      = "github-release-environment"
  user_assigned_identity_id = azurerm_user_assigned_identity.github_release.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = var.github_oidc_subject
}

resource "azurerm_role_assignment" "github_release_acr_push" {
  scope                = azurerm_container_registry.atlas.id
  role_definition_name = "AcrPush"
  principal_id         = azurerm_user_assigned_identity.github_release.principal_id
  principal_type       = "ServicePrincipal"
}
