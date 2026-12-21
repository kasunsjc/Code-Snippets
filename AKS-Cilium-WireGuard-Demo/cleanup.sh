#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
legacy_kubeconfig="$HOME/.kube/config"

: "${ARM_SUBSCRIPTION_ID:?Set ARM_SUBSCRIPTION_ID to the subscription used for deployment.}"
read -r -p "Destroy all Azure resources in this demo's state in subscription $ARM_SUBSCRIPTION_ID? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

legacy_context=""
if [[ -f "$legacy_kubeconfig" ]]; then
  # Match the API endpoint as well as the context name to avoid deleting a namesake.
  cluster="$(terraform -chdir="$TF_DIR" show -json | jq -r '
    .values.root_module.resources[]?
    | select(.address == "azurerm_kubernetes_cluster.this" and (.values.fqdn // "") != "")
    | [.values.name, .values.fqdn] | @tsv
  ')"
  if [[ -n "$cluster" ]]; then
    IFS=$'\t' read -r cluster_name fqdn <<< "$cluster"
    legacy_context="$(kubectl --kubeconfig "$legacy_kubeconfig" config view -o json |
      jq -r --arg name "$cluster_name" --arg server "https://$fqdn" '
        . as $config
        | .contexts[]?
        | select(.name == $name)
        | .context.cluster as $cluster
        | select(any($config.clusters[]?;
            .name == $cluster and (.cluster.server | rtrimstr(":443")) == $server))
        | .name
      ')"
  fi
fi

terraform -chdir="$TF_DIR" destroy

if [[ -n "$legacy_context" ]]; then
  kubectl --kubeconfig "$legacy_kubeconfig" config delete-context "$legacy_context"
  current_context="$(kubectl --kubeconfig "$legacy_kubeconfig" config view -o jsonpath='{.current-context}')"
  if [[ "$current_context" == "$legacy_context" ]]; then
    kubectl --kubeconfig "$legacy_kubeconfig" config unset current-context
  fi
fi

rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup "$SCRIPT_DIR/.kubeconfig"
rm -rf "$TF_DIR/.terraform"
echo "Terraform destroy succeeded; local state, provider files, and demo kubeconfig removed."
