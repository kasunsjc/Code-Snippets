#!/bin/bash
set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

echo -e "${YELLOW}==========================================${NC}"
echo -e "${YELLOW}AKS Istio Service Mesh Add-on Demo - Cleanup${NC}"
echo -e "${YELLOW}==========================================${NC}"
echo ""

read -r -p "This will destroy all Azure resources created by this demo. Continue? [y/N] " CONFIRM
if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 0
fi

if [ -d "$TF_DIR" ] && { [ -f "$TF_DIR/terraform.tfstate" ] || [ -f "$TF_DIR/terraform.tfstate.backup" ] || [ -d "$TF_DIR/.terraform" ]; }; then
    az account show --output none
    ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
    if [[ -z "$ARM_SUBSCRIPTION_ID" ]]; then
        echo "No active Azure subscription. Run 'az account set' before cleanup." >&2
        exit 1
    fi
    export ARM_SUBSCRIPTION_ID

    echo -e "${YELLOW}Initializing Terraform for cleanup...${NC}"
    terraform -chdir="$TF_DIR" init -input=false >/dev/null

    # Read outputs before destroy - they are gone from state afterwards.
    CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw aks_cluster_name 2>/dev/null || true)
    RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw resource_group_name 2>/dev/null || true)
    ISTIO_REVISIONS=$(terraform -chdir="$TF_DIR" output -json istio_revisions 2>/dev/null || true)
    ISTIO_REVISIONS_COMPACT=$(printf '%s' "$ISTIO_REVISIONS" | tr -d '[:space:]')
    ISTIO_REVISION_PATTERN='^\["asm-[0-9]+-[0-9]+"(,"asm-[0-9]+-[0-9]+")*\]$'
    if [[ ! "$ISTIO_REVISIONS_COMPACT" =~ $ISTIO_REVISION_PATTERN ]]; then
        ISTIO_REVISIONS=$(printf 'var.istio_revisions\n' | terraform -chdir="$TF_DIR" console -no-color 2>/dev/null || true)
        ISTIO_REVISIONS_COMPACT=$(printf '%s' "$ISTIO_REVISIONS" | tr -d '[:space:]')
        if [[ "$ISTIO_REVISIONS_COMPACT" == tolist\(*\) ]]; then
            ISTIO_REVISIONS_COMPACT="${ISTIO_REVISIONS_COMPACT#tolist(}"
            ISTIO_REVISIONS_COMPACT="${ISTIO_REVISIONS_COMPACT%)}"
        fi
        ISTIO_REVISIONS_COMPACT="${ISTIO_REVISIONS_COMPACT/,]/]}"
    fi
    if [[ ! "$ISTIO_REVISIONS_COMPACT" =~ $ISTIO_REVISION_PATTERN ]]; then
        echo "Could not read the installed Istio revision from Terraform state or configuration; refusing to run a live revision lookup during destroy." >&2
        echo "Set istio_revisions in terraform.tfvars to the revision installed on this cluster, then retry cleanup." >&2
        exit 1
    fi

    echo -e "${YELLOW}Running terraform destroy...${NC}"
    terraform -chdir="$TF_DIR" destroy -auto-approve -var="istio_revisions=$ISTIO_REVISIONS_COMPACT"
    echo -e "${GREEN}✓ Azure resources destroyed${NC}"
else
    echo -e "${YELLOW}No Terraform state found - skipping destroy${NC}"
fi
echo ""

echo -e "${YELLOW}Removing local Terraform state and provider cache...${NC}"
rm -f "$TF_DIR"/terraform.tfstate "$TF_DIR"/terraform.tfstate.backup
rm -rf "$TF_DIR"/.terraform
echo -e "${GREEN}✓ Local Terraform files removed${NC}"
echo ""

if [ -n "${CLUSTER_NAME:-}" ] && command -v kubectl &>/dev/null; then
    echo -e "${YELLOW}Removing the '$CLUSTER_NAME' entry from your local kubeconfig...${NC}"
    USER_ENTRY_NAME="clusterUser_${RESOURCE_GROUP}_${CLUSTER_NAME}"
    kubectl config delete-context "$CLUSTER_NAME" &>/dev/null || true
    kubectl config delete-cluster "$CLUSTER_NAME" &>/dev/null || true
    kubectl config unset "users.$USER_ENTRY_NAME" &>/dev/null || true
    echo -e "${GREEN}✓ kubeconfig entries removed (or already gone)${NC}"
    echo ""
fi

echo -e "${GREEN}Cleanup complete.${NC}"
