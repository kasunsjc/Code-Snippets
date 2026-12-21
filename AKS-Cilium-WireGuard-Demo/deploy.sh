#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
export KUBECONFIG="$HOME/.kube/config"
umask 077

for tool in terraform az kubectl jq; do
  if ! command -v "$tool" >/dev/null; then
    echo "Missing required tool: $tool" >&2
    exit 1
  fi
done

account_args=(account show --query id --output tsv)
if [[ -n "${ARM_SUBSCRIPTION_ID:-}" ]]; then
  account_args+=(--subscription "$ARM_SUBSCRIPTION_ID")
fi
if ! subscription_id="$(az "${account_args[@]}")" || [[ -z "$subscription_id" ]]; then
  echo "Could not resolve the Azure subscription. Run 'az login', select the demo subscription with 'az account set', and check any ARM_SUBSCRIPTION_ID override." >&2
  exit 1
fi
export ARM_SUBSCRIPTION_ID="$subscription_id"

aks_update_help="$(az aks update --help)"
if [[ "$aks_update_help" != *--acns-transit-encryption-type* ]]; then
  echo "Upgrade Azure CLI or the aks-preview extension to get --acns-transit-encryption-type." >&2
  exit 1
fi

if [[ -e "$TF_DIR/terraform.tfstate" || -e "$SCRIPT_DIR/.kubeconfig" ]]; then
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

mkdir -p "$HOME/.kube"
az aks get-credentials --subscription "$ARM_SUBSCRIPTION_ID" \
  --resource-group "$resource_group" --name "$cluster_name" --file "$KUBECONFIG" \
  --context "$cluster_name"
kubectl config use-context "$cluster_name"
kubectl --context "$cluster_name" apply -f "$SCRIPT_DIR/workload.yaml"
kubectl --context "$cluster_name" wait -n wireguard-demo --for=condition=Ready pod/server pod/client --timeout=300s
kubectl --context "$cluster_name" get pods -n wireguard-demo -o wide

printf '\nBaseline workload ready. kubectl context: %s (%s).\nRun:\n  export ARM_SUBSCRIPTION_ID=%q\n' \
  "$cluster_name" "$KUBECONFIG" "$ARM_SUBSCRIPTION_ID"
