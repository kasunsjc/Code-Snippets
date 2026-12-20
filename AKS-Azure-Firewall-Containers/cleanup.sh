#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TF_DIR="$SCRIPT_DIR/terraform"
DEMO_NAMESPACE=default
CONTROLLER_NAMESPACE=firewall-namespace

if ! command -v terraform >/dev/null 2>&1; then
  echo "terraform is required but was not found in PATH." >&2
  exit 1
fi

terraform -chdir="$TF_DIR" init -input=false
SPOKE_RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw spoke_resource_group_name 2>/dev/null || true)
CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw cluster_name 2>/dev/null || true)
TF_STATE=""
if [[ -f "$TF_DIR/terraform.tfstate" ]]; then
  TF_STATE=$(terraform -chdir="$TF_DIR" state list)
fi

echo "This destroys the hub and spoke resource groups, the hub firewall, and the AKS cluster."
read -r -p "Continue? (y/N) " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

# Detach while the controller is still running so it removes its child policy from the hub.
if [[ -n "$SPOKE_RESOURCE_GROUP" && -n "$CLUSTER_NAME" ]] &&
  grep -Fqx 'azurerm_kubernetes_cluster.this' <<<"$TF_STATE"; then
  for command in az kubectl helm; do
    if ! command -v "$command" >/dev/null 2>&1; then
      echo "$command is required to detach the firewall policy before teardown." >&2
      exit 1
    fi
  done

  if AKS_LOOKUP_ERROR=$(az aks show --resource-group "$SPOKE_RESOURCE_GROUP" --name "$CLUSTER_NAME" 2>&1 >/dev/null); then
    az aks get-credentials \
      --resource-group "$SPOKE_RESOURCE_GROUP" \
      --name "$CLUSTER_NAME" \
      --overwrite-existing

    if kubectl get crd securitypolicyattachments.firewall.networking.azure.io >/dev/null 2>&1; then
      kubectl delete securitypolicyattachment/afc-demo-attachment \
        --namespace "$DEMO_NAMESPACE" \
        --ignore-not-found \
        --wait \
        --timeout=30m
      kubectl delete securitypolicy/afc-demo-policy \
        --namespace "$DEMO_NAMESPACE" \
        --ignore-not-found
    fi
    kubectl delete pod/developer-pod --namespace "$DEMO_NAMESPACE" --ignore-not-found
    helm uninstall azfw-controller --namespace "$CONTROLLER_NAMESPACE" --ignore-not-found
  else
    case "$AKS_LOOKUP_ERROR" in
      "ERROR: (ResourceNotFound)"* | "ERROR: (ResourceGroupNotFound)"*)
        echo "AKS cluster or resource group no longer exists; skipping policy detachment." >&2
        ;;
      *)
        echo "Unable to determine whether the AKS cluster exists; refusing to destroy infrastructure." >&2
        echo "$AKS_LOOKUP_ERROR" >&2
        exit 1
        ;;
    esac
  fi
fi

terraform -chdir="$TF_DIR" destroy -auto-approve
find "$TF_DIR" -maxdepth 1 -type f \( -name '*.tfstate' -o -name '*.tfstate.*' \) -delete
rm -rf "$TF_DIR/.terraform"
echo "Infrastructure destroyed; local Terraform state and provider cache removed."
