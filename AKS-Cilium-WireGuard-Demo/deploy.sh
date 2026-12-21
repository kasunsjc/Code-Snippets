#!/usr/bin/env bash
set -euo pipefail

# Deploy the AKS Cilium WireGuard demo cluster and baseline workload.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

for tool in terraform az kubectl; do
  command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done
az account show --output none
ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
export ARM_SUBSCRIPTION_ID
echo "Using subscription: $ARM_SUBSCRIPTION_ID"

echo "==> Provisioning AKS with Terraform (10-15 minutes)..."
terraform -chdir="$TF_DIR" init
terraform -chdir="$TF_DIR" apply

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
CLUSTER_NAME="$(terraform -chdir="$TF_DIR" output -raw cluster_name)"

ENCRYPTION="$(az aks show -g "$RESOURCE_GROUP" -n "$CLUSTER_NAME" \
  --query 'networkProfile.advancedNetworking.security.transitEncryption.type' -o tsv)"
if [[ -n "$ENCRYPTION" && "$ENCRYPTION" != "None" ]]; then
  echo "Transit encryption is already '$ENCRYPTION'. Use a fresh cluster for the baseline capture." >&2
  exit 1
fi

echo "==> Fetching AKS credentials..."
az aks get-credentials -g "$RESOURCE_GROUP" -n "$CLUSTER_NAME" --overwrite-existing

echo "==> Deploying baseline workload..."
kubectl apply -f "$SCRIPT_DIR/workload.yaml"
kubectl wait -n wireguard-demo --for=condition=Ready pod/server pod/client --timeout=300s
kubectl get pods -n wireguard-demo -o wide

echo ""
echo "Deployment complete. kubectl context: $CLUSTER_NAME"
echo "Next: finish README.md step 1 to record the pod and node addresses."
