#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
unset KUBECONFIG

lab="$(terraform -chdir="$TF_DIR" show -json | jq -c '
  [.values.root_module.resources[]? | .values] as $resources
  | {
      subscriptions: ([$resources[].id | strings | split("/")
        | select(.[1] == "subscriptions") | .[2] | select(length > 0) | ascii_downcase] | unique),
      cluster: (first(.values.root_module.resources[]?
        | select(.address == "azurerm_kubernetes_cluster.this") | .values | {name, fqdn}) // {})
    }
')"
subscription_id="$(jq -er '
  .subscriptions
  | if length == 1 then .[0] else error("Expected one Azure subscription in the demo Terraform state; nothing was destroyed.") end
' <<< "$lab")"
if [[ -n "${ARM_SUBSCRIPTION_ID:-}" ]] &&
   [[ "$(jq -nr --arg id "$ARM_SUBSCRIPTION_ID" '$id | ascii_downcase')" != "$subscription_id" ]]; then
  echo "ARM_SUBSCRIPTION_ID does not match the demo state ($subscription_id). Unset it or use the recorded subscription." >&2
  exit 1
fi
export ARM_SUBSCRIPTION_ID="$subscription_id"

read -r -p "Destroy all Azure resources in this demo's state in subscription $ARM_SUBSCRIPTION_ID? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

context_entry=""
if [[ -f "$HOME/.kube/config" ]]; then
  # Match the API endpoint as well as the context name to avoid deleting a namesake.
  context_entry="$(kubectl config view -o json | jq -r --argjson lab "$lab" '
    $lab.cluster as $target
    | select(($target.fqdn // "") != "")
    | .clusters as $clusters
    | .contexts[]? | select(.name == $target.name)
    | .context.cluster as $cluster
    | select(any($clusters[]?;
        .name == $cluster and (.cluster.server | rtrimstr(":443")) == ("https://" + $target.fqdn)))
    | [.name, $cluster, (.context.user // "")] | @tsv
  ')"
fi

terraform -chdir="$TF_DIR" destroy

if [[ -n "$context_entry" ]]; then
  IFS=$'\t' read -r context cluster_entry user_entry <<< "$context_entry"
  kubectl config delete-context "$context"
  remaining="$(kubectl config view -o json)"
  if [[ "$(jq -r '."current-context"' <<< "$remaining")" == "$context" ]]; then
    kubectl config unset current-context
  fi
  if [[ "$(jq -r --arg name "$cluster_entry" 'any(.contexts[]?; .context.cluster == $name)' <<< "$remaining")" == false ]]; then
    kubectl config delete-cluster "$cluster_entry"
  fi
  if [[ -n "$user_entry" &&
        "$(jq -r --arg name "$user_entry" '
          any(.users[]?; .name == $name) and (any(.contexts[]?; .context.user == $name) | not)
        ' <<< "$remaining")" == true ]]; then
    kubectl config delete-user "$user_entry"
  fi
fi

rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup "$SCRIPT_DIR/.kubeconfig"
rm -rf "$TF_DIR/.terraform"
echo "Terraform destroy succeeded; local state, provider files, and any matching unshared kubeconfig entries removed."
