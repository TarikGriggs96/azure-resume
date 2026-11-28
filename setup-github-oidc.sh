#!/bin/bash
# Sprint 5: let GitHub Actions sign in to Azure with OIDC (no password stored anywhere).
# Safe to run more than once.
set -e

REPO="TarikGriggs96/azure-resume"        # GitHub owner/repo
RG="rg-tgresume-prod-eus2"
ST="sttgresumeprodeus2"                   # website storage account
APP_NAME="gh-azure-resume-deploy"

# 1. An identity for the pipeline (app registration + service principal)
APP_ID=$(az ad app list --display-name "$APP_NAME" --query "[0].appId" --output tsv)
if [ -z "$APP_ID" ]; then
  APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId --output tsv)
  echo "Created app registration $APP_NAME"
fi
az ad sp show --id "$APP_ID" --output none 2>/dev/null || az ad sp create --id "$APP_ID" --output none
SP_ID=$(az ad sp show --id "$APP_ID" --query id --output tsv)

# 2. Trust GitHub: only workflows running on the main branch of this repo can use it
cat > /tmp/github-fic.json <<JSON
{
  "name": "github-main",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:${REPO}:ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}
JSON
az ad app federated-credential create --id "$APP_ID" --parameters /tmp/github-fic.json --output none 2>/dev/null \
  && echo "Federated credential created" || echo "Federated credential already exists"
rm -f /tmp/github-fic.json

# 3. Least privilege: Contributor on the one resource group, upload rights on the website storage
RG_ID=$(az group show --name "$RG" --query id --output tsv)
ST_ID=$(az storage account show --name "$ST" --resource-group "$RG" --query id --output tsv)
az role assignment create --assignee-object-id "$SP_ID" --assignee-principal-type ServicePrincipal \
  --role Contributor --scope "$RG_ID" --output none
az role assignment create --assignee-object-id "$SP_ID" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$ST_ID" --output none
echo "Roles assigned"

# 4. The three values GitHub needs (IDs, not passwords)
echo ""
echo "Add these as GitHub repository secrets:"
echo "AZURE_CLIENT_ID       = $APP_ID"
echo "AZURE_TENANT_ID       = $(az account show --query tenantId --output tsv)"
echo "AZURE_SUBSCRIPTION_ID = $(az account show --query id --output tsv)"
