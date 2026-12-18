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

echo "This destroys the demo resource group, AKS cluster, VNet, firewall IPs, and route table."
read -r -p "Continue? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

if [[ -n "$RESOURCE_GROUP" && -n "$CLUSTER_NAME" ]] &&
  command -v az >/dev/null 2>&1 &&
  command -v kubectl >/dev/null 2>&1 &&
  az aks show --resource-group "$RESOURCE_GROUP" --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  az aks get-credentials \
    --resource-group "$RESOURCE_GROUP" \
    --name "$CLUSTER_NAME" \
    --overwrite-existing

  if kubectl get crd securitypolicyattachments.firewall.networking.azure.io >/dev/null 2>&1; then
    kubectl delete securitypolicyattachment/afc-demo-attachment \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found
    if kubectl get securitypolicyattachment/afc-demo-attachment \
      --namespace "$DEMO_NAMESPACE" >/dev/null 2>&1; then
      kubectl wait \
        --for=delete securitypolicyattachment/afc-demo-attachment \
        --namespace "$DEMO_NAMESPACE" \
        --timeout=30m
    fi

    kubectl delete securitypolicy/afc-demo-policy \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found
    kubectl delete pod/developer-pod \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found
    kubectl delete "azurefirewall/$FIREWALL_NAME" \
      --namespace "$DEMO_NAMESPACE" \
      --ignore-not-found
    if kubectl get "azurefirewall/$FIREWALL_NAME" \
      --namespace "$DEMO_NAMESPACE" >/dev/null 2>&1; then
      kubectl wait \
        --for=delete "azurefirewall/$FIREWALL_NAME" \
        --namespace "$DEMO_NAMESPACE" \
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
