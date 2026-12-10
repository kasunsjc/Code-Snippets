#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
terraform_dir="${root}/terraform"
node_resource_group="rg-kubevirt-lab-dev-nodes"
cleanup_file="${terraform_dir}/terraform.tfstate.cleanup.json"

# Check prerequisites and require the original state before touching Azure.
for command in az terraform kubectl jq; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required command: $command" >&2
    exit 1
  fi
done

if [[ ! -f "${terraform_dir}/terraform.tfstate" ]]; then
  echo "No local Terraform state found. Restore the state before cleaning up the lab." >&2
  exit 1
fi

if ! subscription_id=$(az account show --query id -o tsv) || [[ -z "$subscription_id" ]]; then
  echo "No active Azure CLI subscription. Run 'az login' and 'az account set', then retry." >&2
  exit 1
fi
export ARM_SUBSCRIPTION_ID="$subscription_id"

terraform -chdir="$terraform_dir" init -input=false
state=$(terraform -chdir="$terraform_dir" state pull)
if ! resource_count=$(jq -er '[.resources[] | select(.mode == "managed") | .instances[]] | length' <<<"$state"); then
  echo "Could not inspect Terraform state; state has been retained." >&2
  exit 1
fi

if [[ "$resource_count" != "0" ]]; then
  # Every managed instance must identify the active subscription, including partial state.
  if ! jq -e --arg subscription "$subscription_id" '
    [.resources[] | select(.mode == "managed") | .instances[] |
      (.attributes.id // "" | split("/"))] |
    all(length >= 4 and .[0] == "" and (.[1] | ascii_downcase) == "subscriptions" and
      (.[2] | ascii_downcase) == ($subscription | ascii_downcase))
  ' <<<"$state" >/dev/null; then
    echo "Terraform state has resources with a missing or different subscription; state has been retained." >&2
    exit 1
  fi
  resource_group=$(jq -r '[.resources[] | select(.mode == "managed" and .type == "azurerm_resource_group" and .name == "lab") | .instances[].attributes.name] | first // empty' <<<"$state")
  cluster_name=$(jq -r '[.resources[] | select(.mode == "managed" and .type == "azurerm_kubernetes_cluster" and .name == "lab") | .instances[].attributes.name] | first // empty' <<<"$state")

  if [[ -f "$cleanup_file" ]]; then
    saved=$(cat "$cleanup_file")
    if ! jq -e --arg subscription "$subscription_id" --arg group "$resource_group" --arg cluster "$cluster_name" '
      .subscription_id == $subscription and (.resource_group | type == "string" and length > 0) and
      (.cluster_name | type == "string") and
      ($group == "" or .resource_group == $group) and
      ($cluster == "" or .cluster_name == $cluster)
    ' <<<"$saved" >/dev/null; then
      echo "Saved cleanup identifiers do not match this state and subscription; state has been retained." >&2
      exit 1
    fi
    resource_group=$(jq -r '.resource_group' <<<"$saved")
    cluster_name=$(jq -r '.cluster_name' <<<"$saved")
  fi
  if [[ -z "$resource_group" ]]; then
    echo "The resource group name is missing from Terraform state; state has been retained." >&2
    exit 1
  fi

  # Require explicit confirmation before destroying the cluster and its workloads.
  az account show --query '{name:name, state:state}' -o table
  echo "This destroys the lab resources in $resource_group, including any AKS cluster, workloads, and data."
  if ! read -r -p "Are you sure? (yes/no): " confirmation; then
    echo "No confirmation received; cleanup cancelled." >&2
    exit 1
  fi
  if [[ "$confirmation" != "yes" ]]; then
    echo "Cleanup cancelled."
    exit 0
  fi
  if [[ ! -f "$cleanup_file" ]]; then
    umask 077
    temp_cleanup=$(mktemp "${terraform_dir}/terraform.tfstate.cleanup.XXXXXX")
    jq -n --arg subscription "$subscription_id" --arg group "$resource_group" --arg cluster "$cluster_name" \
      '{subscription_id: $subscription, resource_group: $group, cluster_name: $cluster}' >"$temp_cleanup"
    mv "$temp_cleanup" "$cleanup_file"
  fi
  terraform -chdir="$terraform_dir" destroy -input=false -auto-approve
else
  if [[ ! -f "$cleanup_file" ]] || ! jq -e --arg subscription "$subscription_id" '
    .subscription_id == $subscription and (.resource_group | type == "string" and length > 0) and
    (.cluster_name | type == "string")
  ' "$cleanup_file" >/dev/null; then
    echo "No matching saved cleanup identifiers found; state has been retained." >&2
    exit 1
  fi
  resource_group=$(jq -r '.resource_group' "$cleanup_file")
  cluster_name=$(jq -r '.cluster_name' "$cleanup_file")
fi

# Keep state for investigation if Azure resource groups still exist.
for group in "$resource_group" "$node_resource_group"; do
  if ! exists=$(az group exists --subscription "$subscription_id" --name "$group" -o tsv); then
    echo "Could not verify resource group $group; Terraform state has been retained." >&2
    exit 1
  fi
  if [[ "$exists" != "false" ]]; then
    echo "Resource group $group may still exist (Azure returned '$exists'); Terraform state has been retained." >&2
    exit 1
  fi
done

# Remove only the lab-named context if it still points to this cluster.
if [[ -z "$cluster_name" ]]; then
  echo "No cluster was recorded; skipping kubeconfig cleanup."
else
  kubeconfig=$(kubectl config view -o json)
  context_count=$(jq -r --arg name "$cluster_name" '[.contexts[]? | select(.name == $name)] | length' <<<"$kubeconfig")
  if [[ "$context_count" != "0" ]]; then
    context_cluster=$(jq -r --arg name "$cluster_name" '.contexts[] | select(.name == $name) | .context.cluster // ""' <<<"$kubeconfig")
    if [[ "$context_cluster" != "$cluster_name" ]]; then
      echo "Context $cluster_name points to a different cluster; remove it manually if appropriate. Terraform state has been retained." >&2
      exit 1
    fi
    kubectl config delete-context "$cluster_name"
    current_context=$(kubectl config view -o jsonpath='{.current-context}')
    if [[ "$current_context" == "$cluster_name" ]]; then
      kubectl config unset current-context
    fi
  else
    echo "Kubeconfig context $cluster_name is already absent."
  fi
fi

# Remove local state and provider cache only after successful verification.
rm -f "${terraform_dir}/terraform.tfstate" "${terraform_dir}/terraform.tfstate.backup" "$cleanup_file"
rm -rf "${terraform_dir}/.terraform"
echo "Cleanup complete. The lab context, Azure resource groups, local Terraform state, and provider cache were removed."
