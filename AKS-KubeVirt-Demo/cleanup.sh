#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
terraform_dir="${root}/terraform"
node_resource_group="rg-kubevirt-lab-dev-nodes"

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

# Never destroy resources using state from a different subscription.
state_subscription=$(terraform -chdir="$terraform_dir" output -raw subscription_id)
if [[ "$state_subscription" != "$subscription_id" ]]; then
  echo "The Terraform state belongs to a different subscription; select that subscription first." >&2
  exit 1
fi
resource_group=$(terraform -chdir="$terraform_dir" output -raw resource_group_name)
cluster_name=$(terraform -chdir="$terraform_dir" output -raw cluster_name)
if [[ -z "$resource_group" || -z "$cluster_name" ]]; then
  echo "The resource group or cluster name is missing from Terraform state; state has been retained." >&2
  exit 1
fi

# Require explicit confirmation before destroying the cluster and its workloads.
az account show --query '{name:name, state:state}' -o table
echo "This destroys AKS cluster $cluster_name in $resource_group, its workloads, and their data."
if ! read -r -p "Are you sure? (yes/no): " confirmation; then
  echo "No confirmation received; cleanup cancelled." >&2
  exit 1
fi
if [[ "$confirmation" != "yes" ]]; then
  echo "Cleanup cancelled."
  exit 0
fi
terraform -chdir="$terraform_dir" init -input=false
terraform -chdir="$terraform_dir" destroy -input=false -auto-approve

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

# Remove local state and provider cache only after successful verification.
rm -f "${terraform_dir}/terraform.tfstate" "${terraform_dir}/terraform.tfstate.backup"
rm -rf "${terraform_dir}/.terraform"
echo "Cleanup complete. The lab context, Azure resource groups, local Terraform state, and provider cache were removed."
