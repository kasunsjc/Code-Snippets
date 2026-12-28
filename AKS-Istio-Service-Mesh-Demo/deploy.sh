#!/bin/bash
set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
OBSERVABILITY_DIR="$SCRIPT_DIR/kubernetes-manifests/observability"
APP_NAMESPACE="bookinfo"

echo -e "${GREEN}==========================================${NC}"
echo -e "${GREEN}AKS Istio Service Mesh Add-on Demo - Deploy${NC}"
echo -e "${GREEN}==========================================${NC}"
echo ""

#############################################
# Prerequisites
#############################################
echo -e "${YELLOW}Checking prerequisites...${NC}"
for cmd in az terraform kubectl jq openssl curl; do
    if ! command -v "$cmd" &>/dev/null; then
        echo -e "${RED}Error: '$cmd' is not installed or not on PATH${NC}"
        exit 1
    fi
done
echo -e "${GREEN}✓ az, terraform, kubectl, jq, openssl, curl found${NC}"

if ! az account show --output none; then
    echo -e "${RED}Error: Not logged into Azure. Run 'az login' first.${NC}"
    exit 1
fi
ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
if [[ -z "$ARM_SUBSCRIPTION_ID" ]]; then
    echo -e "${RED}Error: No active Azure subscription. Run 'az account set' first.${NC}"
    exit 1
fi
export ARM_SUBSCRIPTION_ID
echo -e "${GREEN}✓ Logged into Azure subscription: $(az account show --query name -o tsv)${NC}"

# Terraform auto-detects a supported Istio revision with this extension command.
if ! az extension show --name aks-preview &>/dev/null; then
    echo -e "${YELLOW}Installing the aks-preview extension required for Istio revision detection...${NC}"
    az extension add --name aks-preview --only-show-errors
fi
if ! az aks mesh get-revisions --help >/dev/null 2>&1; then
    echo -e "${RED}Error: 'az aks mesh get-revisions' is unavailable. Install or update the aks-preview extension before deploying.${NC}"
    exit 1
fi
echo ""

#############################################
# Terraform: provision AKS + the Istio add-on
#############################################
echo -e "${YELLOW}Running terraform init/apply...${NC}"
pushd "$TF_DIR" >/dev/null
terraform init -input=false

# Pin the installed revision before apply so a legacy state is migrated without
# selecting a newer default, and later plans do not need live revision lookup.
CONFIGURED_ISTIO_REVISIONS=$(printf 'jsonencode(var.istio_revisions)\n' | terraform console -no-color)
if [[ "$CONFIGURED_ISTIO_REVISIONS" == "[]" ]]; then
    for TFVARS_FILE in terraform.tfvars terraform.tfvars.json *.auto.tfvars *.auto.tfvars.json; do
        [[ -f "$TFVARS_FILE" ]] || continue
        if [[ "$TFVARS_FILE" == *.json ]]; then
            HAS_ISTIO_REVISIONS=$(jq -e 'has("istio_revisions")' "$TFVARS_FILE" >/dev/null 2>&1 && echo true || echo false)
        else
            HAS_ISTIO_REVISIONS=$(grep -Eq '^[[:space:]]*istio_revisions[[:space:]]*=' "$TFVARS_FILE" && echo true || echo false)
        fi
        if [[ "$HAS_ISTIO_REVISIONS" == "true" ]]; then
            echo -e "${RED}Error: 'istio_revisions' is explicitly empty in $TFVARS_FILE. Remove that setting or configure a revision before deploying.${NC}"
            exit 1
        fi
    done

    ISTIO_REVISIONS=$(terraform output -json istio_revisions 2>/dev/null || true)
    if ! jq -e 'type == "array" and length > 0 and all(.[]; type == "string" and test("^asm-[0-9]+-[0-9]+$"))' >/dev/null 2>&1 <<<"$ISTIO_REVISIONS"; then
        LOCATION=$(printf 'var.location\n' | terraform console -no-color | tr -d '"')
        KUBERNETES_VERSION=$(printf 'var.kubernetes_version\n' | terraform console -no-color | tr -d '"')
        DEFAULT_REVISION=$(bash "$TF_DIR/scripts/default-istio-revision.sh" "$LOCATION" "$KUBERNETES_VERSION" | jq -er '.revision')
        ISTIO_REVISIONS=$(jq -cn --arg revision "$DEFAULT_REVISION" '[$revision]')
    fi

    printf '\nistio_revisions = %s\n' "$ISTIO_REVISIONS" >> terraform.tfvars
    echo -e "${GREEN}✓ Pinned Istio revision(s) in terraform.tfvars: $ISTIO_REVISIONS${NC}"
fi

terraform apply -auto-approve
popd >/dev/null
echo -e "${GREEN}✓ Terraform apply complete${NC}"
echo ""

RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw resource_group_name)
CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw aks_cluster_name)
ISTIO_REVISION=$(terraform -chdir="$TF_DIR" output -json istio_revisions | jq -r '.[0]')
EXTERNAL_GATEWAY_ENABLED=$(terraform -chdir="$TF_DIR" output -raw external_ingress_gateway_enabled)
MONITORING_ENABLED=$(terraform -chdir="$TF_DIR" output -raw monitoring_enabled)

echo -e "${BLUE}Resource group:${NC} $RESOURCE_GROUP"
echo -e "${BLUE}Cluster name:${NC}   $CLUSTER_NAME"
echo -e "${BLUE}Istio revision:${NC} $ISTIO_REVISION"
echo ""

#############################################
# Connect kubectl + verify the add-on
#############################################
echo -e "${YELLOW}Fetching AKS credentials...${NC}"
az aks get-credentials --resource-group "$RESOURCE_GROUP" --name "$CLUSTER_NAME" --overwrite-existing
echo -e "${GREEN}✓ kubectl configured${NC}"
echo ""

# Bookinfo runs in its own namespace; 'default' stays outside the mesh so it
# can act as an untrusted client for the security lessons.
echo -e "${YELLOW}Creating the '$APP_NAMESPACE' namespace with sidecar injection...${NC}"
kubectl create namespace "$APP_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace "$APP_NAMESPACE" "istio.io/rev=$ISTIO_REVISION" --overwrite
echo -e "${GREEN}✓ Namespace ready${NC}"
echo ""

if [ "$MONITORING_ENABLED" = "true" ]; then
    echo -e "${YELLOW}Waiting for the Azure Managed Prometheus PodMonitor CRD...${NC}"
    PODMONITOR_CRD="podmonitors.azmonitoring.coreos.com"
    for _ in $(seq 1 24); do
        if kubectl get crd "$PODMONITOR_CRD" >/dev/null 2>&1; then
            break
        fi
        sleep 5
    done
    if ! kubectl wait --for=condition=Established "crd/$PODMONITOR_CRD" --timeout=120s >/dev/null; then
        echo -e "${RED}Error: Azure Managed Prometheus PodMonitor CRD is unavailable. Confirm enable_monitoring=true and retry.${NC}"
        exit 1
    fi
    echo -e "${GREEN}✓ PodMonitor CRD is ready${NC}"
    echo ""

    echo -e "${YELLOW}Configuring Istio proxy metric scraping...${NC}"
    kubectl apply -f "$OBSERVABILITY_DIR/istio-bookinfo-podmonitor.yaml"
    kubectl apply -f "$OBSERVABILITY_DIR/istio-control-plane-podmonitor.yaml"
    echo -e "${GREEN}✓ Istio PodMonitors applied (Bookinfo, istiod, ingress gateway)${NC}"
    echo ""

    # Terraform grants you 'Grafana Admin'; the role can take a few minutes to
    # propagate, so retry until the Prometheus data source is visible.
    echo -e "${YELLOW}Importing the official Istio dashboards into Azure Managed Grafana...${NC}"
    if ! az extension show --name amg &>/dev/null; then
        az extension add --name amg --only-show-errors
    fi
    GRAFANA_NAME=$(terraform -chdir="$TF_DIR" output -raw grafana_name)
    PROM_UID=""
    for _ in $(seq 1 30); do
        PROM_UID=$(az grafana data-source list -g "$RESOURCE_GROUP" -n "$GRAFANA_NAME" \
            --query "[?type=='prometheus'].uid | [0]" -o tsv 2>/dev/null || true)
        if [ -n "$PROM_UID" ]; then
            break
        fi
        sleep 20
    done
    if [ -n "$PROM_UID" ]; then
        # Official Istio dashboards from grafana.com (the same ones self-hosted
        # Istio ships in samples/addons). A fixed uid makes re-runs overwrite.
        for dashboard in 7639:istio-mesh 7636:istio-service 7630:istio-workload \
            7645:istio-control-plane 11829:istio-performance; do
            DASHBOARD_ID="${dashboard%%:*}"
            DASHBOARD_FILE=$(mktemp)
            curl -fsSL "https://grafana.com/api/dashboards/$DASHBOARD_ID/revisions/latest/download" |
                sed "s/\${DS_PROMETHEUS}/$PROM_UID/g" |
                jq --arg uid "${dashboard#*:}" '.uid = $uid' > "$DASHBOARD_FILE"
            az grafana dashboard import -g "$RESOURCE_GROUP" -n "$GRAFANA_NAME" \
                --definition "$DASHBOARD_FILE" --overwrite true --output none
            echo -e "${GREEN}✓ Imported $(jq -r .title "$DASHBOARD_FILE")${NC}"
            rm -f "$DASHBOARD_FILE"
        done
    else
        echo -e "${YELLOW}Grafana access not ready yet; import dashboards 7639, 7636, 7630, 7645 and 11829 manually later.${NC}"
    fi
    echo ""
fi

echo -e "${YELLOW}Waiting for istiod ($ISTIO_REVISION) to be ready...${NC}"
kubectl wait --for=condition=Ready pod -l "app=istiod,istio.io/rev=$ISTIO_REVISION" -n aks-istio-system --timeout=300s
echo -e "${GREEN}✓ istiod is running${NC}"
echo ""

#############################################
# Enable sidecar injection + deploy bookinfo
#############################################
ISTIO_MINOR=$(echo "$ISTIO_REVISION" | sed -E 's/asm-([0-9]+)-([0-9]+)/\1.\2/')
BOOKINFO_URL="https://raw.githubusercontent.com/istio/istio/release-${ISTIO_MINOR}/samples/bookinfo/platform/kube/bookinfo.yaml"
echo -e "${YELLOW}Deploying the bookinfo sample app (Istio ${ISTIO_MINOR} manifests)...${NC}"
kubectl apply -n "$APP_NAMESPACE" -f "$BOOKINFO_URL"
echo -e "${GREEN}✓ bookinfo applied${NC}"
echo ""

echo -e "${YELLOW}Waiting for the Bookinfo deployments to roll out...${NC}"
for deployment in details-v1 productpage-v1 ratings-v1 reviews-v1 reviews-v2 reviews-v3; do
    kubectl rollout status "deployment/${deployment}" -n "$APP_NAMESPACE" --timeout=300s
done

echo -e "${YELLOW}Verifying that Bookinfo pods are Ready with injected sidecars...${NC}"
# Istio revisions on Kubernetes 1.29+ (e.g. asm-1-30) inject istio-proxy as a
# "native sidecar" initContainer (restartPolicy: Always) instead of a regular
# container, so its status lives under initContainerStatuses, not
# containerStatuses - check both so this works on either sidecar model.
for selector in \
    "app=details,version=v1" \
    "app=productpage,version=v1" \
    "app=ratings,version=v1" \
    "app=reviews,version=v1" \
    "app=reviews,version=v2" \
    "app=reviews,version=v3"; do
    if ! kubectl get pods -n "$APP_NAMESPACE" -l "$selector" -o json | jq -e '
        (.items | length) > 0 and
        all(.items[];
            (.status.containerStatuses // []) + (.status.initContainerStatuses // []) as $allStatuses |
            .metadata.deletionTimestamp == null and
            .status.phase == "Running" and
            any($allStatuses[]; .name == "istio-proxy" and .ready == true) and
            any((.status.containerStatuses // [])[]; .name != "istio-proxy" and .ready == true)
        )
    ' >/dev/null; then
        echo -e "${RED}Error: Bookinfo pods for selector '$selector' are not fully ready with injected sidecars.${NC}"
        kubectl get pods -n "$APP_NAMESPACE" -l "$selector"
        exit 1
    fi
done
echo -e "${GREEN}✓ Bookinfo pods are ready with sidecars${NC}"
echo ""

GATEWAY_IP=""
if [ "$EXTERNAL_GATEWAY_ENABLED" = "true" ]; then
    echo -e "${YELLOW}Waiting for the external ingress gateway's public IP...${NC}"
    for _ in $(seq 1 30); do
        GATEWAY_IP=$(kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
        if [ -n "$GATEWAY_IP" ]; then
            break
        fi
        sleep 10
    done

    if [ -n "$GATEWAY_IP" ]; then
        echo -e "${GREEN}✓ External gateway IP is ready${NC}"
    else
        echo -e "${YELLOW}Gateway IP is not ready yet. Check it later with:${NC}"
        echo "  kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress"
    fi

    # Self-signed cert for the gateway's HTTPS listener (demo only - browsers
    # will show a certificate warning). The secret must live in the gateway's
    # namespace so the ingress gateway can load it.
    echo -e "${YELLOW}Creating a self-signed TLS certificate for the gateway...${NC}"
    CERT_DIR=$(mktemp -d)
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=bookinfo-demo" \
        -keyout "$CERT_DIR/tls.key" -out "$CERT_DIR/tls.crt" 2>/dev/null
    kubectl create secret tls bookinfo-gateway-cert -n aks-istio-ingress \
        --cert="$CERT_DIR/tls.crt" --key="$CERT_DIR/tls.key" --dry-run=client -o yaml | kubectl apply -f -
    rm -rf "$CERT_DIR"
    echo -e "${GREEN}✓ TLS secret 'bookinfo-gateway-cert' ready${NC}"
fi
echo ""

echo -e "${GREEN}==========================================${NC}"
echo -e "${GREEN}Deployment complete!${NC}"
echo -e "${GREEN}==========================================${NC}"
echo ""
echo -e "${BLUE}Istio revision:${NC}        $ISTIO_REVISION"
if [ -n "${GATEWAY_IP:-}" ]; then
    echo -e "${BLUE}Gateway IP:${NC}            $GATEWAY_IP"
    echo -e "${BLUE}Bookinfo app:${NC}          Not exposed yet; apply the optional Gateway and VirtualService demos"
    echo "  kubectl apply -f kubernetes-manifests/ingress/gateway.yaml"
    echo "  kubectl apply -f kubernetes-manifests/ingress/virtualservice-productpage.yaml"
    echo "  curl http://$GATEWAY_IP/productpage"
    echo "  curl -k https://$GATEWAY_IP/productpage   # self-signed cert"
elif [ "$EXTERNAL_GATEWAY_ENABLED" = "true" ]; then
    echo -e "${YELLOW}Gateway IP not ready yet - check later with:${NC}"
    echo "  kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress"
else
    echo -e "${YELLOW}External gateway is disabled: lessons 2, 4, 5 and 6 need it.${NC}"
    echo "  Set external_ingress_gateway_enabled = true in terraform.tfvars and rerun ./deploy.sh."
fi
GRAFANA_ENDPOINT=$(terraform -chdir="$TF_DIR" output -raw grafana_endpoint 2>/dev/null || true)
if [ -n "$GRAFANA_ENDPOINT" ] && [ "$GRAFANA_ENDPOINT" != "null" ]; then
    echo -e "${BLUE}Azure Managed Grafana:${NC} $GRAFANA_ENDPOINT"
    echo -e "${BLUE}Istio dashboards:${NC}      $GRAFANA_ENDPOINT/d/istio-mesh (Mesh), istio-service, istio-workload, istio-control-plane, istio-performance"
fi
echo ""
echo "Next steps: follow README.md 'Demo walkthrough'. Each lesson has its own"
echo "Setup and Cleanup, so you can run them in any order from this fresh state:"
echo "  1. Sidecar injection   2. Ingress          3. Mutual TLS"
echo "  4. Traffic management  5. Authorization    6. Observability"
