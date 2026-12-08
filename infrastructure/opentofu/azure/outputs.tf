# Values for the GitHub `release` environment (variables, not secrets: none of them grants access
# on its own; access requires a GitHub OIDC token matching github_oidc_subject).
output "azure_client_id" {
  description = "AZURE_CLIENT_ID for azure/login (the managed identity's client ID)."
  value       = azurerm_user_assigned_identity.github_release.client_id
}

output "azure_tenant_id" {
  description = "AZURE_TENANT_ID for azure/login."
  value       = azurerm_user_assigned_identity.github_release.tenant_id
}

output "registry_login_server" {
  description = "Registry host to push to, e.g. <name>.azurecr.io."
  value       = azurerm_container_registry.atlas.login_server
}
