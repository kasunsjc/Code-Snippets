#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
terraform_dir="${root}/terraform"
node_resource_group="rg-kubevirt-lab-dev-nodes"

for command in az terraform; do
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

state_subscription=$(terraform -chdir="$terraform_dir" output -raw subscription_id)
if [[ "$state_subscription" != "$subscription_id" ]]; then
  echo "The Terraform state belongs to a different subscription; select that subscription first." >&2
  exit 1
fi
resource_group=$(terraform -chdir="$terraform_dir" output -raw resource_group_name)
if [[ -z "$resource_group" ]]; then
  echo "The resource group name is missing from Terraform state; state has been retained." >&2
  exit 1
fi

az account show --query '{name:name, state:state}' -o table
echo "This destroys the AKS lab, its workloads, and their data."
echo "Review the Terraform destroy plan and confirm it to proceed."
terraform -chdir="$terraform_dir" init -input=false
terraform -chdir="$terraform_dir" destroy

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

rm -f "${terraform_dir}/terraform.tfstate" "${terraform_dir}/terraform.tfstate.backup"
rm -rf "${terraform_dir}/.terraform"
echo "Cleanup complete. Azure resource groups, local Terraform state, and provider cache were removed."
