#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
terraform_dir="${root}/terraform"

# Check prerequisites before provisioning any Azure resources.
for command in az terraform kubectl jq; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required command: $command" >&2
    exit 1
  fi
done

if ! kubectl version --client -o json | jq -e '.clientVersion.gitVersion | test("^v1\\.(35|36|37)\\.")' >/dev/null; then
  echo "Kubernetes 1.36 requires a kubectl client version from 1.35 through 1.37." >&2
  exit 1
fi

# Use one subscription for both Azure CLI and Terraform operations.
if ! subscription_id=$(az account show --query id -o tsv) || [[ -z "$subscription_id" ]]; then
  echo "No active Azure CLI subscription. Sign in and select a subscription." >&2
  if [[ ! -t 0 ]]; then
    echo "Run 'az login' and 'az account set', then retry." >&2
    exit 1
  fi
  read -r -p "Sign in with Azure CLI now? [y/N] " answer
  if [[ ! "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
    echo "Select a subscription with 'az login' and 'az account set', then retry." >&2
    exit 1
  fi
  az login
  subscription_id=$(az account show --query id -o tsv)
  if [[ -z "$subscription_id" ]]; then
    echo "No active subscription after login. Run 'az account set', then retry." >&2
    exit 1
  fi
fi
export ARM_SUBSCRIPTION_ID="$subscription_id"
az account show --query '{name:name, state:state}' -o table

# Refuse to apply an existing state from another subscription.
terraform -chdir="$terraform_dir" init -input=false
if [[ -f "${terraform_dir}/terraform.tfstate" ]]; then
  state=$(terraform -chdir="$terraform_dir" state pull)
  if ! resource_count=$(jq -er '[.resources[] | select(.mode == "managed") | .instances[]] | length' <<<"$state"); then
    echo "Could not inspect Terraform state; deployment cancelled." >&2
    exit 1
  fi
  if [[ "$resource_count" != "0" ]]; then
    if ! state_subscription=$(terraform -chdir="$terraform_dir" output -raw subscription_id) || [[ "$state_subscription" != "$subscription_id" ]]; then
      echo "The existing Terraform state has no matching subscription; select the original subscription first." >&2
      exit 1
    fi
  fi
fi
# Apply the saved plan without a second approval prompt.
terraform -chdir="$terraform_dir" plan -out=.terraform/lab.tfplan
terraform -chdir="$terraform_dir" apply .terraform/lab.tfplan
rm -f "${terraform_dir}/.terraform/lab.tfplan"

# Select the provisioned cluster before installing cluster-wide components.
resource_group=$(terraform -chdir="$terraform_dir" output -raw resource_group_name)
cluster=$(terraform -chdir="$terraform_dir" output -raw cluster_name)
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
  --name "$cluster" --overwrite-existing
kubectl config use-context "$cluster"

bash "${root}/install-kubevirt.sh"
