#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

: "${ARM_SUBSCRIPTION_ID:?Set ARM_SUBSCRIPTION_ID to the subscription used for deployment.}"
read -r -p "Destroy all Azure resources in this demo's state in subscription $ARM_SUBSCRIPTION_ID? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

terraform -chdir="$TF_DIR" destroy

rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup "$SCRIPT_DIR/.kubeconfig"
rm -rf "$TF_DIR/.terraform"
echo "Terraform destroy succeeded; local state, provider files, and demo kubeconfig removed."
