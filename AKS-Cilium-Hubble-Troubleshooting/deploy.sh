#!/bin/bash
set -euo pipefail

# ============================================================
# Deploy AKS (Azure CNI powered by Cilium + ACNS), Hubble UI
# and the sample workloads for the Hubble troubleshooting demo.
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
MANIFEST_DIR="$SCRIPT_DIR/kubernetes-manifests"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

print_message() { echo -e "${GREEN}==>${NC} $1"; }
print_error()   { echo -e "${RED}ERROR:${NC} $1"; }
print_warning() { echo -e "${YELLOW}WARNING:${NC} $1"; }

check_prerequisites() {
    print_message "Checking prerequisites..."

    for tool in terraform az kubectl; do
        if ! command -v "$tool" &> /dev/null; then
            print_error "$tool is not installed. Please install it first."
            exit 1
        fi
    done

    if ! command -v hubble &> /dev/null; then
        print_warning "Hubble CLI not found. Install it before running hubble-connect.sh (see README)."
    fi

    if ! az account show &> /dev/null; then
        print_error "Not logged in to Azure. Please run 'az login' first."
        exit 1
    fi

    print_message "Prerequisites check passed!"
}

terraform_apply() {
    print_message "Provisioning infrastructure with Terraform..."
    print_warning "This may take 10-15 minutes..."

    terraform -chdir="$TF_DIR" init -upgrade
    terraform -chdir="$TF_DIR" apply -auto-approve
}

get_credentials() {
    RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw resource_group_name)
    CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw cluster_name)

    print_message "Fetching AKS credentials..."
    az aks get-credentials \
        --resource-group "$RESOURCE_GROUP" \
        --name "$CLUSTER_NAME" \
        --overwrite-existing
}

wait_for_hubble_relay() {
    print_message "Waiting for Hubble relay and its client certificates..."

    for _ in $(seq 1 60); do
        if kubectl get deployment hubble-relay -n kube-system &> /dev/null \
            && kubectl get secret hubble-relay-client-certs -n kube-system &> /dev/null; then
            kubectl rollout status deployment/hubble-relay -n kube-system --timeout=5m
            return
        fi
        sleep 10
    done

    print_error "Hubble relay was not found in kube-system after 10 minutes. Is ACNS observability enabled?"
    exit 1
}

deploy_hubble_ui() {
    print_message "Deploying Hubble UI..."
    kubectl apply -f "$MANIFEST_DIR/00-hubble-ui.yaml"
    kubectl rollout status deployment/hubble-ui -n kube-system --timeout=5m
}

deploy_demo_app() {
    print_message "Deploying demo workloads..."
    kubectl apply -f "$MANIFEST_DIR/01-demo-app.yaml"
    kubectl rollout status deployment/backend -n hubble-demo --timeout=5m
    kubectl rollout status deployment/frontend -n hubble-demo --timeout=5m
    kubectl rollout status deployment/untrusted-client -n hubble-demo --timeout=5m
}

show_summary() {
    echo ""
    print_message "Deployment complete!"
    echo ""
    echo "  Resource group : $RESOURCE_GROUP"
    echo "  AKS cluster    : $CLUSTER_NAME"
    echo ""
    echo "Next steps:"
    echo "  ./hubble-connect.sh        # configure Hubble CLI + port-forward relay (4245) and UI (12000)"
    echo "  hubble observe -n hubble-demo"
    echo "  open http://localhost:12000"
    echo "  Follow README.md for the troubleshooting scenarios."
}

check_prerequisites
terraform_apply
get_credentials
wait_for_hubble_relay
deploy_hubble_ui
deploy_demo_app
show_summary
