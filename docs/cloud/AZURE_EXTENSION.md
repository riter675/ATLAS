# Azure extension — prepared, not deployed

Code: [`infrastructure/opentofu/azure/`](../../infrastructure/opentofu/azure/).

> **Status.** The configuration is written, formatted, validated, and tested offline against a mocked provider (5/5 tests, `evidence/cloud/tofu-checks.log`). **Nothing has been created in Azure**: no `tofu plan` against a real subscription, no `tofu apply`. Deploying requires the owner's explicit decision, their subscription, and the inputs below. The local demonstration needs none of this.

## 1. Purpose

Give the `release` job of the GitHub workflow a place to publish signed images in Azure, **without any stored secret**. GitHub's OIDC token for the `release` environment is exchanged for an Azure token, through a federated credential on a managed identity that may only push to one registry.

```mermaid
sequenceDiagram
  participant GH as GitHub Actions<br/>job in environment "release"
  participant EID as Microsoft Entra ID
  participant ACR as Azure Container Registry
  GH->>GH: request OIDC token<br/>(sub = repo:…:environment:release)
  GH->>EID: token exchange (azure/login, client-id of the managed identity)
  EID->>EID: issuer, audience and subject must match the federated credential exactly
  EID-->>GH: short-lived Azure access token
  GH->>ACR: push image + signatures (role AcrPush, scope: this registry)
```

## 2. Resources to be created

| Resource | Configuration | Why |
|---|---|---|
| Resource group `rg-atlas-supply-chain` | region `westeurope` by default | Lifecycle boundary: deleting it removes everything below. |
| Container registry `atlasregistry<6 hex>` | **Basic** tier, **admin user disabled**, anonymous pull off | Image, signature and attestation storage. Cosign signatures and attestations are stored as OCI artifacts next to the image. |
| User-assigned managed identity `id-atlas-github-release` | — | The identity the CI job acts as. |
| Federated identity credential | issuer `https://token.actions.githubusercontent.com`, audience `api://AzureADTokenExchange`, subject = **exactly** `var.github_oidc_subject` | Trusts only GitHub tokens of the `release` environment of one repository. There is no client secret to leak or rotate. |
| Role assignment | `AcrPush` on the registry only | Can push and pull to this registry. Cannot manage it, delete it, or reach anything else. |

**Not created:** no AKS or any other compute, no network resources, no Key Vault. See §7.

## 3. Estimated cost

The figures come from the Azure Retail Prices API (`westeurope`, consumption prices, list price in USD), queried on 2026-12-08:

| Item | Unit price | Monthly estimate |
|---|---|---|
| Container Registry Basic | 0.1666 USD per day | **≈ 5 USD** (30 days) |
| Storage beyond the 10 GB included in Basic | 0.10 USD per GB-month | 0 for this demo (one image is well under 1 GB) |
| Managed identity | free ("Managed identities can be used at no extra cost", Microsoft Learn) | 0 |
| Resource group, role assignment, federated credential | no charge found in Microsoft's documentation | 0 (not verified as an explicit statement) |

These are list prices, before taxes or any agreement. Check the [pricing page](https://azure.microsoft.com/pricing/details/container-registry/) for your region and currency before deploying. Data egress (pulling images out of Azure) is billed separately and is not estimated here.

## 4. Region

The default is `westeurope` (Netherlands): an EU region, close to a France-based owner. `francecentral` is a valid alternative if data must stay in France. Set it with `location`.

## 5. Permissions

| Who | Needs | When |
|---|---|---|
| The person running `tofu apply` | `Contributor` on the subscription or the target resource group, **plus** the right to create role assignments: `User Access Administrator` or `Role Based Access Control Administrator`, ideally constrained to `AcrPush` | once, at deployment |
| The GitHub `release` job | nothing stored: OIDC plus the managed identity, which has `AcrPush` on one registry | every release |

The deploying user's rights are the sensitive part. Prefer a role assignment scoped to the resource group, created for the occasion and removed afterwards.

## 6. Deploy (when decided)

1. **Get the exact OIDC subject; do not guess it.**
   - Repositories created after 2026-07-15 use GitHub's immutable format, which contains numeric IDs: `repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:release`.
   - Older repositories use `repo:OWNER/REPO:environment:release`.
   - The variable's validation accepts both formats, and rejects branch subjects and wildcards (tested).
2. **Plan and apply.**

   ```bash
   cd infrastructure/opentofu/azure
   cp example.tfvars terraform.tfvars    # git-ignored; fill in subscription_id and github_oidc_subject
   az login                             # or ARM_USE_OIDC in a pipeline
   tofu init                            # provider pinned by .terraform.lock.hcl (signed hashes)
   tofu plan -out atlas.plan            # read the plan: 5 resources, nothing else
   tofu apply atlas.plan
   ```

3. **Configure the repository.** In the GitHub environment `release`, set these as variables (they are not secrets):
   - `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID`, with the values from `tofu output`;
   - the registry host, `registry_login_server`.
4. **Push from the workflow.** In the `release` job, add `azure/login` (pinned by SHA) with `client-id`, `tenant-id` and `subscription-id`, then `az acr login` and push. The job already has `id-token: write`.

For team use, keep the state in an `azurerm` backend: a dedicated storage account, private access, versioning, and access through Entra ID only. The state contains resource IDs, not secrets, but it controls the infrastructure.

## 7. Clean up

```bash
cd infrastructure/opentofu/azure
tofu destroy          # removes the 5 resources, including every image in the registry
```

Then check in the portal, or with `az group show -n rg-atlas-supply-chain`, that the resource group is gone, and remove any temporary role assignment given to the deploying user. The cost stops when the registry is deleted, because Basic is billed per day.

## 8. Not prepared, on purpose

- **AKS.** A cluster is the expensive part (nodes billed per hour), and the admission-control demonstration already runs locally on kind. Moving it to AKS would mean:
  - installing Kyverno with the same policies;
  - adding a keyless attestor for CI signatures;
  - allowing only the ACR host.
- **Private endpoints and network rules.** These need the Premium tier (higher cost). Basic is reachable over the internet and protected by Entra ID authentication only.
- **Microsoft Defender for Containers.** Paid and out of scope; Grype covers scanning here.
