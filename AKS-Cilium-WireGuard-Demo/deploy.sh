#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
export KUBECONFIG="$SCRIPT_DIR/.kubeconfig"
umask 077

for tool in terraform az kubectl jq; do
  if ! command -v "$tool" >/dev/null; then
    echo "Missing required tool: $tool" >&2
    exit 1
  fi
done

: "${ARM_SUBSCRIPTION_ID:?Set ARM_SUBSCRIPTION_ID to your demo subscription first.}"
az account show --subscription "$ARM_SUBSCRIPTION_ID" --output none

aks_update_help="$(az aks update --help)"
if [[ "$aks_update_help" != *--acns-transit-encryption-type* ]]; then
  echo "Upgrade Azure CLI or the aks-preview extension to get --acns-transit-encryption-type." >&2
  exit 1
fi

if [[ -e "$TF_DIR/terraform.tfstate" || -e "$KUBECONFIG" ]]; then
  echo "This setup requires a fresh lab. Inspect the existing state and use cleanup.sh before starting again." >&2
  exit 1
fi

echo "Provisioning two billable AKS nodes in subscription $ARM_SUBSCRIPTION_ID..."
terraform -chdir="$TF_DIR" init
terraform -chdir="$TF_DIR" apply

resource_group="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
cluster_name="$(terraform -chdir="$TF_DIR" output -raw cluster_name)"
profile="$(az aks show --subscription "$ARM_SUBSCRIPTION_ID" \
  --resource-group "$resource_group" --name "$cluster_name" \
  --query '{version:kubernetesVersion,network:networkProfile}' --output json)"

jq '{version, network: (.network | {networkPlugin, networkPluginMode, networkDataplane, advancedNetworking})}' \
  <<< "$profile"
if ! jq -e '
  .network | .networkPlugin == "azure" and .networkPluginMode == "overlay"
  and .networkDataplane == "cilium" and (.advancedNetworking.security != null)
  and ((.advancedNetworking.security.transitEncryption.type // "None") | ascii_downcase == "none")
' <<< "$profile" >/dev/null; then
  echo "Expected Azure CNI Overlay with Cilium, ACNS security and transit encryption off." >&2
  exit 1
fi

az aks get-credentials --subscription "$ARM_SUBSCRIPTION_ID" \
  --resource-group "$resource_group" --name "$cluster_name" --file "$KUBECONFIG"
kubectl apply -f "$SCRIPT_DIR/workload.yaml"
kubectl wait -n wireguard-demo --for=condition=Ready pod/server pod/client --timeout=300s
kubectl get pods -n wireguard-demo -o wide

printf '\nBaseline workload ready. Run:\n  export KUBECONFIG=%q\n' "$KUBECONFIG"
