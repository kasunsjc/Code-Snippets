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
if [[ "$RESOURCE_GROUP_ID" != "/subscriptions/$ARM_SUBSCRIPTION_ID/"* ]]; then
  echo "The demo state belongs to a different subscription. Select the deployment subscription with az account set." >&2
  exit 1
fi

echo "WARNING: This destroys the demo resource group '$RESOURCE_GROUP' and its contents."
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

echo "==> Removing local Terraform state and provider files..."
rm -f "$TF_DIR/terraform.tfstate" "$TF_DIR/terraform.tfstate.backup"
rm -rf "$TF_DIR/.terraform"

echo "==> Cleanup complete. Check Azure DevOps for any remaining demo pool entry or sample pipeline."
