#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

for tool in az terraform; do
  if ! command -v "$tool" >/dev/null; then
    echo "Required tool not found: $tool" >&2
    exit 1
  fi
done

az account show --output none
ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export ARM_SUBSCRIPTION_ID

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
RESOURCE_GROUP_ID="$(terraform -chdir="$TF_DIR" output -raw resource_group_id)"
POOL_NAME="$(terraform -chdir="$TF_DIR" output -raw pool_name)"
ADO_ORG_URL="$(terraform -chdir="$TF_DIR" output -raw azure_devops_organization_url)"
ADO_PROJECT="$(terraform -chdir="$TF_DIR" output -raw azure_devops_project)"
API="$ADO_ORG_URL/${ADO_PROJECT// /%20}/_apis"
# Microsoft Entra resource ID for Azure DevOps.
ADO_RESOURCE="499b84ac-1321-427f-aa17-267ca6975798"
if [[ "$RESOURCE_GROUP_ID" != "/subscriptions/$ARM_SUBSCRIPTION_ID/"* ]]; then
  echo "The demo state belongs to a different subscription. Select the deployment subscription with az account set." >&2
  exit 1
fi

echo "WARNING: This destroys the demo resource group '$RESOURCE_GROUP' and its contents,"
echo "and deletes the '$POOL_NAME' agent pool, test repository and pipelines from $ADO_ORG_URL."
echo "Active Azure subscription: $ARM_SUBSCRIPTION_ID"
if ! read -r -p "Continue? (y/N) " confirm || [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

echo "==> Destroying infrastructure with Terraform..."
terraform -chdir="$TF_DIR" destroy -auto-approve -input=false

RESOURCE_GROUP_EXISTS="$(az group exists --subscription "$ARM_SUBSCRIPTION_ID" --name "$RESOURCE_GROUP" -o tsv)"
if [[ "$RESOURCE_GROUP_EXISTS" != false ]]; then
  echo "Could not verify removal of '$RESOURCE_GROUP'. Keeping local Terraform files for investigation." >&2
  exit 1
fi

echo "==> Removing test pipelines and repository '$POOL_NAME'..."
for PIPELINE_NAME in "$POOL_NAME" "$POOL_NAME-load-pattern" "$POOL_NAME-weekend-pattern"; do
  PIPELINE_ID="$(az rest --resource "$ADO_RESOURCE" --url "$API/build/definitions?name=$PIPELINE_NAME&api-version=7.1" --query "value[0].id" -o tsv || true)"
  if [[ -n "$PIPELINE_ID" ]]; then
    az rest --method delete --resource "$ADO_RESOURCE" --url "$API/build/definitions/$PIPELINE_ID?api-version=7.1" || echo "Could not delete pipeline '$PIPELINE_NAME'." >&2
  fi
done
REPO_ID="$(az rest --resource "$ADO_RESOURCE" --url "$API/git/repositories/$POOL_NAME?api-version=7.1" --query id -o tsv 2>/dev/null || true)"
if [[ -n "$REPO_ID" ]]; then
  az rest --method delete --resource "$ADO_RESOURCE" --url "$API/git/repositories/$REPO_ID?api-version=7.1" || echo "Could not delete repository '$POOL_NAME'." >&2
fi

# Destroying the Azure resource leaves the agent pool registered in Azure DevOps.
echo "==> Removing agent pool '$POOL_NAME' from Azure DevOps..."
POOL_ID="$(az rest --resource "$ADO_RESOURCE" --url "$ADO_ORG_URL/_apis/distributedtask/pools?poolName=$POOL_NAME&api-version=7.1" --query "value[0].id" -o tsv || true)"
if [[ -n "$POOL_ID" ]]; then
  az rest --method delete --resource "$ADO_RESOURCE" --url "$ADO_ORG_URL/_apis/distributedtask/pools/$POOL_ID?api-version=7.1" ||
    echo "Could not delete agent pool '$POOL_NAME'. Remove it in Organization settings > Agent pools." >&2
else
  echo "Agent pool '$POOL_NAME' not found or not accessible in Azure DevOps."
fi

echo "==> Removing local Terraform state and provider files..."
rm -f "$TF_DIR/terraform.tfstate" "$TF_DIR/terraform.tfstate.backup"
rm -rf "$TF_DIR/.terraform"

echo "==> Cleanup complete."
