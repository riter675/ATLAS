# Offline tests of the Azure extension: a mocked azurerm provider, so no credentials, no API call
# and no cost. They check the security properties of the plan, not Azure itself.
#   cd infrastructure/opentofu/azure && tofu init -backend=false && tofu test

mock_provider "azurerm" {
  mock_resource "azurerm_container_registry" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ContainerRegistry/registries/atlasregistry000000"
    }
  }
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
      principal_id = "11111111-1111-1111-1111-111111111111"
    }
  }
}

variables {
  subscription_id     = "00000000-0000-0000-0000-000000000000"
  github_oidc_subject = "repo:octo-org@123456/atlas@456789:environment:release"
}

run "least_privilege_plan" {
  command = plan

  assert {
    condition     = azurerm_container_registry.atlas.admin_enabled == false
    error_message = "the registry admin user must stay disabled"
  }
  assert {
    condition     = azurerm_container_registry.atlas.sku == "Basic"
    error_message = "the demo uses the Basic tier only (cost)"
  }
  assert {
    condition     = azurerm_role_assignment.github_release_acr_push.role_definition_name == "AcrPush"
    error_message = "the CI identity gets AcrPush, nothing broader"
  }
  assert {
    condition     = azurerm_role_assignment.github_release_acr_push.scope == azurerm_container_registry.atlas.id
    error_message = "the role is scoped to the registry, not the resource group or subscription"
  }
  assert {
    condition     = azurerm_federated_identity_credential.github_release.issuer == "https://token.actions.githubusercontent.com"
    error_message = "only GitHub Actions tokens are trusted"
  }
  assert {
    condition     = azurerm_federated_identity_credential.github_release.subject == "repo:octo-org@123456/atlas@456789:environment:release"
    error_message = "the trusted subject is exactly the configured release environment"
  }
  assert {
    condition     = azurerm_federated_identity_credential.github_release.audience == tolist(["api://AzureADTokenExchange"])
    error_message = "audience must be api://AzureADTokenExchange"
  }
}

run "legacy_subject_format_accepted" {
  command = plan
  variables {
    github_oidc_subject = "repo:octo-org/atlas:environment:release"
  }
}

run "branch_subject_rejected" {
  command = plan
  variables {
    github_oidc_subject = "repo:octo-org/atlas:ref:refs/heads/main"
  }
  expect_failures = [var.github_oidc_subject]
}

run "wildcard_subject_rejected" {
  command = plan
  variables {
    github_oidc_subject = "repo:octo-org/*:environment:release"
  }
  expect_failures = [var.github_oidc_subject]
}

run "bad_subscription_rejected" {
  command = plan
  variables {
    subscription_id = "my-subscription"
  }
  expect_failures = [var.subscription_id]
}
