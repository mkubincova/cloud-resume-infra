# Cloud Resume Challenge: infrastructure

Bicep templates for the API side of my [Cloud Resume Challenge](https://cloudresumechallenge.dev/) project on Azure: the Cosmos DB (Table API) database that stores the visitor count, and the Flex Consumption Function App that serves it, together with the storage and monitoring the app needs.

Not managed here (yet): the website storage account, the Cloudflare DNS records, and the identities used by the GitHub pipelines.

Related repositories: the frontend repo (static site, deployed to Azure Storage) and the backend repo (Function code, deployed to the Function App created here).

## What gets deployed

Everything goes into one resource group, `cloud-resume-rg`. Names get a suffix derived from the resource group ID, so redeploying into the same group always produces the same names.

| Resource                                      | Name                              | Module                       |
| --------------------------------------------- | --------------------------------- | ---------------------------- |
| Cosmos DB account (Table API, free tier)      | `cloud-resume-db-<suffix>`        | `modules/cosmos.bicep`       |
| Table                                         | `visitors`                        | `modules/cosmos.bicep`       |
| Storage account for the Function App          | `apistorage<suffix>`              | `modules/function-app.bicep` |
| Blob container for the deployment package     | `app-package-<function app name>` | `modules/function-app.bicep` |
| Log Analytics workspace (1 GB/day cap)        | `<function app name>-logs`        | `modules/function-app.bicep` |
| Application Insights                          | `<function app name>-ai`          | `modules/function-app.bicep` |
| Flex Consumption plan (FC1, Linux)            | `<function app name>-plan`        | `modules/function-app.bicep` |
| Function App (Python 3.12, CORS for the site) | `cloud-resume-api-<suffix>`       | `modules/function-app.bicep` |

## Repository layout

```
.
├── main.bicep                    entry point: computes names, calls the modules
├── modules/
│   ├── cosmos.bicep              Cosmos DB account + visitors table
│   └── function-app.bicep        storage, monitoring, plan, Function App
├── .github/workflows/infra.yml   lint, what-if on PRs, deploy on merge to main
└── README.md
```

`main.bicep` passes the Cosmos account name (a module output) into the Function App module, which is also what makes Bicep deploy the database first.

## Prerequisites

- Azure CLI (`az`), signed in with `az login`
- Bicep, installed on first use by `az bicep install`
- VS Code with the Bicep extension (IntelliSense, snippets, API version suggestions)

## One-time setup

### 1. Resource group

```bash
az group create -n cloud-resume-rg -l germanywestcentral
```

### 2. Identity for the pipeline

The pipeline signs in to Azure with OIDC, so no password or key is stored in GitHub. Each run presents a token whose **subject** says which repo and branch it comes from, and Azure only accepts it if a federated credential has exactly the same subject.

**Find the subject for this repo.** Newer repositories include the numeric owner and repository IDs in the subject, while older ones use the plain `repo:owner/name` form. Check which one applies:

```bash
gh api repos/YOUR_GITHUB_USERNAME/cloud-resume-infra \
  --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"'
```

The result looks like `repo:mkubincova@53515286/cloud-resume-infra@1513527108`. If a login ever fails with `AADSTS700213`, the error message prints the exact subject GitHub sent, so you can copy it from there. The first run of the pipeline is the real test, because the format can differ between repos.

**Create the identity.** Run this where `az` is logged in (Azure Cloud Shell works), with the subject from above:

```bash
SUBJECT="repo:mkubincova@53515286/cloud-resume-infra@1513527108"

APP_ID=$(az ad app create --display-name github-cloud-resume-infra --query appId -o tsv)
az ad sp create --id $APP_ID

# Pushes to main
az ad app federated-credential create --id $APP_ID --parameters '{
  "name": "github-main",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "'"$SUBJECT"':ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}'

# Pull requests (the what-if preview)
az ad app federated-credential create --id $APP_ID --parameters '{
  "name": "github-pr",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "'"$SUBJECT"':pull_request",
  "audiences": ["api://AzureADTokenExchange"]
}'

# Permission: manage resources in this one resource group, nothing else
RG_ID=$(az group show -n cloud-resume-rg --query id -o tsv)
az role assignment create --assignee $APP_ID --role "Contributor" --scope $RG_ID

echo "AZURE_CLIENT_ID=$APP_ID"
echo "AZURE_TENANT_ID=$(az account show --query tenantId -o tsv)"
echo "AZURE_SUBSCRIPTION_ID=$(az account show --query id -o tsv)"
```

**Portal alternative.** In Entra ID, open **App registrations → the app → Certificates & secrets → Federated credentials → Add credential**. The _GitHub Actions_ scenario only builds the plain `repo:owner/name` subject. When the repo uses the ID form, choose **Other issuer** instead:

- Issuer: `https://token.actions.githubusercontent.com`
- Type: Explicit subject identifier
- Value: the subject plus `:ref:refs/heads/main` (or `:pull_request`)
- Audience: `api://AzureADTokenExchange`

Add one credential for `main` and one for pull requests.

Contributor can create and change resources, but it cannot create role assignments. If the templates ever need to assign roles (for example for managed identities), the identity will also need a role that allows that, scoped to this resource group.

### 3. GitHub secrets

In the repo: **Settings → Secrets and variables → Actions**. Add `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID` with the values printed above. They are identifiers, not passwords.

## Deploying

### From a laptop

```bash
az bicep lint --file main.bicep

# preview: changes nothing
az deployment group what-if -g cloud-resume-rg -f main.bicep

# apply
az deployment group create -g cloud-resume-rg -f main.bicep
```

### From the pipeline

| Event                                                          | What runs                                                                          |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Pull request touching `main.bicep`, `modules/` or the workflow | lint, build, what-if                                                               |
| Push to `main` touching those paths                            | lint, build, what-if (for the log), deploy                                         |
| Manual run (workflow_dispatch)                                 | same as a push; the credential only trusts `main`, so it fails from other branches |

Runs of the same branch are queued, never overlapped or cancelled.

## Design notes

- **Incremental mode and what-if noise.** Deployments only add or update; they never delete resources that the template does not mention. What-if lists many properties Azure sets on its own (for example on the Cosmos account) as "deletes". Those are false positives. A few lines keep appearing on every run, and learning to skip them is part of using what-if.
- **Free tier is permanent.** `enableFreeTier: true` is set in `main.bicep` for the Cosmos module. Azure allows one free-tier account per subscription and does not let you change the setting after creation, so the template must keep saying `true` for this account, and must never be pointed at a second resource group with the same flag.
- **No secrets in the repo or in outputs.** The Cosmos and storage keys are read with `listKeys()` while deploying and written straight into the Function App's settings. Outputs contain names only.
- **Bicep cannot create table rows.** The template creates the `visitors` table but not the counter row inside it. The backend creates the row on first use (or it is added by hand in Data Explorer).
- **Connection strings, not managed identity.** The Function App reaches storage and Cosmos with keys stored in its app settings. Cosmos DB for Table supports passwordless access too, so this is a candidate for a later upgrade.
- **Flex Consumption app settings.** Flex rejects several settings that regular function apps use; the runtime and scale settings live in `functionAppConfig` instead. If a deployment complains about a setting, check there first.
- **The `.funcignore` of the backend repo** matters for what ships to the Function App, but not for this repo.

## After the first deployment

Checklist for switching the live site from the old hand-made resources to these:

- [ ] Backend repo: change `app-name` in its workflow to the new Function App name
- [ ] Grant the backend pipeline's identity Website Contributor on the new Function App
- [ ] Make sure the counter row exists in the new `visitors` table, with the current count
- [ ] Deploy the backend, then call `https://<new hostname>/api/visitor-count` once
- [ ] Frontend repo: update `API_URL` in `counter.js` and push (the pipeline purges the Cloudflare cache)
- [ ] Check the live site shows the count, and the browser console has no CORS errors
- [ ] Delete the old function app, plan, storage account, Application Insights and Cosmos account one at a time (not the whole old resource group, which still holds the website storage)

## Costs

- Cosmos DB: free tier covers the first 1000 RU/s and 25 GB; the table is set to 400 RU/s.
- Function App: Flex Consumption is pay per use and has a monthly free grant, far above what a resume counter needs.
- Log Analytics has a daily ingestion cap of 1 GB so logging cannot run away.
- A small budget alert in Cost Management is set on the subscription.

Check current numbers on the Azure pricing pages before relying on them.

## Possible next steps

- Managed identity for storage and Cosmos access instead of connection strings
- Role assignments and the pipeline identities defined in Bicep
- Website storage account in the template
- Terraform as an optional second implementation of the same stack (for example for the Cloudflare DNS records)
