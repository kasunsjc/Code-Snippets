#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
terraform_dir="${root}/terraform"

for command in az terraform kubectl jq virtctl; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required command: $command" >&2
    if [[ "$command" == "virtctl" ]]; then
      echo "Install virtctl and ensure it is on PATH: https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/" >&2
    fi
    exit 1
  fi
done

if ! kubectl version --client -o json | jq -e '.clientVersion.gitVersion | test("^v1\\.(35|36|37)\\.")' >/dev/null; then
  echo "Kubernetes 1.36 requires a kubectl client version from 1.35 through 1.37." >&2
  exit 1
fi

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

terraform -chdir="$terraform_dir" init -input=false
if [[ -f "${terraform_dir}/terraform.tfstate" ]]; then
  state_subscription=$(terraform -chdir="$terraform_dir" output -raw subscription_id)
  if [[ "$state_subscription" != "$subscription_id" ]]; then
    echo "The existing Terraform state belongs to a different subscription; select that subscription first." >&2
    exit 1
  fi
fi
terraform -chdir="$terraform_dir" plan -out=.terraform/lab.tfplan
terraform -chdir="$terraform_dir" apply .terraform/lab.tfplan
rm -f "${terraform_dir}/.terraform/lab.tfplan"

resource_group=$(terraform -chdir="$terraform_dir" output -raw resource_group_name)
cluster=$(terraform -chdir="$terraform_dir" output -raw cluster_name)
kubeconfig=$(mktemp)
trap 'rm -f "$kubeconfig"' EXIT
export KUBECONFIG="$kubeconfig"
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
  --name "$cluster" --file "$kubeconfig" --overwrite-existing

bash "${root}/install-kubevirt.sh"
