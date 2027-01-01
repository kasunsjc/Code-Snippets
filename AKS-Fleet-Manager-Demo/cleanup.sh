#!/usr/bin/env bash
set -euo pipefail

# Destroy all resources created by the AKS Fleet Manager demo.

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
FLEET_NAME="$(terraform -chdir="$TF_DIR" output -raw fleet_name 2>/dev/null || true)"
CLUSTER_NAMES="$(terraform -chdir="$TF_DIR" output -raw cluster_names 2>/dev/null || true)"
STANDALONE_CLUSTER="$(terraform -chdir="$TF_DIR" output -raw standalone_cluster_name 2>/dev/null || true)"

if [[ -n "$STANDALONE_CLUSTER" ]]; then
  echo "==> Removing the membership created by connect-cluster.sh (if any)..."
  az fleet member delete -g "$RESOURCE_GROUP" -f "$FLEET_NAME" -n "${STANDALONE_CLUSTER}-member" --yes 2>/dev/null || true
fi

echo "==> Destroying infrastructure with Terraform..."
terraform -chdir="$TF_DIR" destroy -auto-approve

if command -v kubectl >/dev/null; then
  echo "==> Removing kubeconfig contexts, clusters and users..."
  current="$(kubectl config current-context 2>/dev/null || true)"
  for ctx in fleet-hub $CLUSTER_NAMES; do
    [[ "$current" == "$ctx" ]] && kubectl config unset current-context >/dev/null
    cluster="$(kubectl config view -o jsonpath="{.contexts[?(@.name=='$ctx')].context.cluster}")"
    user="$(kubectl config view -o jsonpath="{.contexts[?(@.name=='$ctx')].context.user}")"
    kubectl config delete-context "$ctx" 2>/dev/null || true
    [[ -n "$cluster" ]] && kubectl config delete-cluster "$cluster" 2>/dev/null || true
    [[ -n "$user" ]] && kubectl config delete-user "$user" 2>/dev/null || true
  done
fi

echo "==> Removing local Terraform state and provider files..."
rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup
rm -rf "$TF_DIR/.terraform"

echo "==> Cleanup complete!"
