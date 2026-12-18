#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TF_DIR="$SCRIPT_DIR/terraform"
DEMO_NAMESPACE=default
FIREWALL_NAME=example-firewall
CONTROLLER_NAMESPACE=firewall-namespace

if ! command -v terraform >/dev/null 2>&1; then
  echo "terraform is required but was not found in PATH." >&2
  exit 1
fi

terraform -chdir="$TF_DIR" init -input=false
RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw resource_group_name 2>/dev/null || true)
CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw cluster_name 2>/dev/null || true)
TF_STATE=""
if [[ -f "$TF_DIR/terraform.tfstate" ]]; then
  TF_STATE=$(terraform -chdir="$TF_DIR" state list)
fi

echo "This destroys the demo resource group, AKS cluster, VNet, firewall IPs, and route table."
read -r -p "Continue? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

CLUSTER_EXISTS=false
if [[ -n "$RESOURCE_GROUP" && -n "$CLUSTER_NAME" ]] &&
  grep -Fqx 'azurerm_kubernetes_cluster.this' <<<"$TF_STATE"; then
  if ! command -v az >/dev/null 2>&1 || ! az account show >/dev/null 2>&1; then
    echo "Azure CLI access is required to check for and safely clean up the AKS controller-managed firewall." >&2
    exit 1
  fi

  if AZ_CLUSTER_NAME=$(az aks show \
    --resource-group "$RESOURCE_GROUP" \
    --name "$CLUSTER_NAME" \
    --query name --output tsv 2>&1); then
    CLUSTER_EXISTS=true
  elif [[ "$AZ_CLUSTER_NAME" != *ResourceNotFound* ]]; then
    echo "Could not safely check the AKS cluster; refusing to destroy infrastructure:" >&2
    echo "$AZ_CLUSTER_NAME" >&2
    exit 1
  fi
fi

if [[ "$CLUSTER_EXISTS" == true ]]; then
  for command in kubectl helm; do
    if ! command -v "$command" >/dev/null 2>&1; then
      echo "$command is required to safely remove the controller-managed firewall before Terraform teardown." >&2
      exit 1
    fi
  done

  az aks get-credentials \
    --resource-group "$RESOURCE_GROUP" \
    --name "$CLUSTER_NAME" \
    --overwrite-existing

  if ! ATTACHMENT_CRD=$(kubectl get crd securitypolicyattachments.firewall.networking.azure.io \
    --ignore-not-found -o name); then
    echo "Could not safely check the controller CRD; refusing to destroy infrastructure." >&2
    exit 1
  fi

  if [[ -n "$ATTACHMENT_CRD" ]]; then
    if ! ATTACHMENT=$(kubectl get securitypolicyattachment/afc-demo-attachment \
      --namespace "$DEMO_NAMESPACE" --ignore-not-found -o name); then
      echo "Could not safely check the policy attachment; refusing to destroy infrastructure." >&2
      exit 1
    fi
    if [[ -n "$ATTACHMENT" ]]; then
      kubectl delete securitypolicyattachment/afc-demo-attachment \
        --namespace "$DEMO_NAMESPACE" \
        --ignore-not-found \
        --wait \
        --timeout=30m
      echo "Waiting 90 seconds for pod SNAT restoration before removing the firewall route..."
      sleep 90
    fi

    terraform -chdir="$TF_DIR" apply -auto-approve -var="enable_firewall_route=false"
    kubectl delete securitypolicy/afc-demo-policy \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found
    kubectl delete pod/developer-pod \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found

    if ! FIREWALL=$(kubectl get "azurefirewall/$FIREWALL_NAME" \
      --namespace "$DEMO_NAMESPACE" --ignore-not-found -o name); then
      echo "Could not safely check the AzureFirewall resource; refusing to destroy infrastructure." >&2
      exit 1
    fi
    if [[ -n "$FIREWALL" ]]; then
      kubectl delete "$FIREWALL" \
        --namespace "$DEMO_NAMESPACE" \
        --ignore-not-found \
        --wait \
        --timeout=45m
    fi
    helm uninstall azfw-controller \
      --namespace "$CONTROLLER_NAMESPACE" \
      --ignore-not-found
  fi
fi

terraform -chdir="$TF_DIR" destroy -auto-approve
find "$TF_DIR" -maxdepth 1 -type f \( -name '*.tfstate' -o -name '*.tfstate.*' \) -delete
rm -rf "$TF_DIR/.terraform"
echo "Infrastructure destroyed; local Terraform state and provider cache removed."
