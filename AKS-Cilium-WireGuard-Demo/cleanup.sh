#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
kubeconfig="$HOME/.kube/config"
kube=(kubectl --kubeconfig "$kubeconfig")

: "${ARM_SUBSCRIPTION_ID:?Set ARM_SUBSCRIPTION_ID to the subscription used for deployment.}"
read -r -p "Destroy all Azure resources in this demo's state in subscription $ARM_SUBSCRIPTION_ID? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

context_entry=""
if [[ -f "$kubeconfig" ]]; then
  # Match the API endpoint as well as the context name to avoid deleting a namesake.
  cluster="$(terraform -chdir="$TF_DIR" show -json | jq -r '
    .values.root_module.resources[]?
    | select(.address == "azurerm_kubernetes_cluster.this" and (.values.fqdn // "") != "")
    | [.values.name, .values.fqdn] | @tsv
  ')"
  if [[ -n "$cluster" ]]; then
    IFS=$'\t' read -r cluster_name fqdn <<< "$cluster"
    context_entry="$("${kube[@]}" config view -o json |
      jq -r --arg name "$cluster_name" --arg server "https://$fqdn" '
        . as $config
        | .contexts[]?
        | select(.name == $name)
        | .context.cluster as $cluster
        | select(any($config.clusters[]?;
            .name == $cluster and (.cluster.server | rtrimstr(":443")) == $server))
        | [.name, .context.cluster, (.context.user // "")] | @tsv
      ')"
  fi
fi

terraform -chdir="$TF_DIR" destroy

if [[ -n "$context_entry" ]]; then
  IFS=$'\t' read -r context cluster_entry user_entry <<< "$context_entry"
  "${kube[@]}" config delete-context "$context"
  remaining="$("${kube[@]}" config view -o json)"
  if [[ "$(jq -r '."current-context"' <<< "$remaining")" == "$context" ]]; then
    "${kube[@]}" config unset current-context
  fi
  if [[ "$(jq -r --arg name "$cluster_entry" 'any(.contexts[]?; .context.cluster == $name)' <<< "$remaining")" == false ]]; then
    "${kube[@]}" config delete-cluster "$cluster_entry"
  fi
  if [[ -n "$user_entry" &&
        "$(jq -r --arg name "$user_entry" '
          any(.users[]?; .name == $name) and (any(.contexts[]?; .context.user == $name) | not)
        ' <<< "$remaining")" == true ]]; then
    "${kube[@]}" config delete-user "$user_entry"
  fi
fi

rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup "$SCRIPT_DIR/.kubeconfig"
rm -rf "$TF_DIR/.terraform"
echo "Terraform destroy succeeded; local state, provider files, and any matching unshared kubeconfig entries removed."
