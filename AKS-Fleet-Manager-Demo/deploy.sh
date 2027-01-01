#!/usr/bin/env bash
set -euo pipefail

# Deploy the AKS Fleet Manager demo: hub fleet, six clusters, and the staged update strategy.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

for tool in terraform az kubectl; do
  command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done
az account show --output none
ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
export ARM_SUBSCRIPTION_ID
echo "Using subscription: $ARM_SUBSCRIPTION_ID"

echo "==> Installing/updating the Azure CLI fleet extension..."
az extension add --name fleet --upgrade --only-show-errors

echo "==> Provisioning Fleet Manager and clusters with Terraform (20-25 minutes)..."
terraform -chdir="$TF_DIR" init
terraform -chdir="$TF_DIR" apply

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
FLEET_NAME="$(terraform -chdir="$TF_DIR" output -raw fleet_name)"
CLUSTER_NAMES="$(terraform -chdir="$TF_DIR" output -raw cluster_names)"
STANDALONE_CLUSTER="$(terraform -chdir="$TF_DIR" output -raw standalone_cluster_name)"

echo "==> Fetching credentials for the fleet hub and all clusters..."
az fleet get-credentials -g "$RESOURCE_GROUP" -n "$FLEET_NAME" --context fleet-hub --overwrite-existing
for cluster in $CLUSTER_NAMES; do
  az aks get-credentials -g "$RESOURCE_GROUP" -n "$cluster" --overwrite-existing
done

echo ""
echo "Deployment complete."
echo "  Resource group: $RESOURCE_GROUP"
echo "  Fleet:          $FLEET_NAME (kubectl context: fleet-hub)"
echo "  Standalone:     $STANDALONE_CLUSTER (not yet a fleet member)"
echo ""
echo "Next steps:"
echo "  1. kubectl get memberclusters --context fleet-hub"
echo "  2. ./deploy-samples.sh"
echo "  3. ./connect-cluster.sh $RESOURCE_GROUP $STANDALONE_CLUSTER"
echo "  4. ./update-run.sh create demo-full-upgrade full"
