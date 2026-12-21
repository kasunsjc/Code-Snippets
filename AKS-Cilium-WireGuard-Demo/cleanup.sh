#!/usr/bin/env bash
set -euo pipefail

# Destroy all resources created by the AKS Cilium WireGuard demo.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

az account show --output none
ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
export ARM_SUBSCRIPTION_ID

echo "WARNING: This destroys all demo resources in subscription $ARM_SUBSCRIPTION_ID."
read -r -p "Continue? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name 2>/dev/null || true)"
CLUSTER_NAME="$(terraform -chdir="$TF_DIR" output -raw cluster_name 2>/dev/null || true)"

echo "==> Destroying infrastructure with Terraform..."
terraform -chdir="$TF_DIR" destroy -auto-approve

if [[ -n "$CLUSTER_NAME" ]] && command -v kubectl >/dev/null; then
  echo "==> Removing kubeconfig context, cluster and user..."
  if [[ "$(kubectl config current-context 2>/dev/null || true)" == "$CLUSTER_NAME" ]]; then
    kubectl config unset current-context >/dev/null
  fi
  kubectl config delete-context "$CLUSTER_NAME" 2>/dev/null || true
  kubectl config delete-cluster "$CLUSTER_NAME" 2>/dev/null || true
  kubectl config delete-user "clusterUser_${RESOURCE_GROUP}_${CLUSTER_NAME}" 2>/dev/null || true
fi

echo "==> Removing local Terraform state and provider files..."
rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup "$SCRIPT_DIR/.kubeconfig"
rm -rf "$TF_DIR/.terraform"

echo "==> Cleanup complete!"
