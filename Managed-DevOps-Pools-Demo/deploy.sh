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

if [[ ! -f "$TF_DIR/terraform.tfvars" ]]; then
  echo "Copy terraform/terraform.tfvars.example to terraform/terraform.tfvars and edit it before deploying." >&2
  exit 1
fi

az account show --output none
ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export ARM_SUBSCRIPTION_ID

echo "==> Registering resource providers (first run can take a few minutes)..."
az provider register --namespace Microsoft.DevOpsInfrastructure --wait
az provider register --namespace Microsoft.DevCenter --wait
az provider register --namespace Microsoft.Compute --wait

echo "==> Deploying to Azure subscription $ARM_SUBSCRIPTION_ID..."
terraform -chdir="$TF_DIR" init
terraform -chdir="$TF_DIR" apply

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
POOL_NAME="$(terraform -chdir="$TF_DIR" output -raw pool_name)"
echo "==> Deployment complete"
echo "  Resource group : $RESOURCE_GROUP"
echo "  Linux pool     : $POOL_NAME"
echo "Set pool.name to '$POOL_NAME' in azure-pipelines.yml, then authorize and run the pipeline as described in README.md."
