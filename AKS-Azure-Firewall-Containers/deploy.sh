#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TF_DIR="$SCRIPT_DIR/terraform"
DEMO_NAMESPACE=default
FIREWALL_NAME=example-firewall
CONTROLLER_NAMESPACE=firewall-namespace
CONTROLLER_VERSION=20261109.1

for command in terraform az kubectl helm; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "$command is required but was not found in PATH." >&2
    exit 1
  fi
done

if ! az account show >/dev/null 2>&1; then
  echo "Sign in to Azure first by running 'az login'." >&2
  exit 1
fi

az provider register --namespace Microsoft.ContainerService --wait
az provider register --namespace Microsoft.Network --wait

terraform -chdir="$TF_DIR" init -input=false

# Preserve an existing route during repeat deployments; never detach a live firewall route.
ROUTE_ARGS=()
TF_STATE=""
if [[ -f "$TF_DIR/terraform.tfstate" ]]; then
  TF_STATE=$(terraform -chdir="$TF_DIR" state list)
fi
if grep -Fqx 'azurerm_subnet_route_table_association.aks[0]' <<<"$TF_STATE"; then
  FIREWALL_PRIVATE_IP=$(terraform -chdir="$TF_DIR" output -raw firewall_private_ip)
  ROUTE_ARGS=(
    -var="enable_firewall_route=true"
    -var="firewall_private_ip=$FIREWALL_PRIVATE_IP"
  )
fi

# Bash 3.2 treats an empty array as unset under nounset.
if ! grep -Fqx 'azurerm_kubernetes_cluster.this' <<<"$TF_STATE"; then
  echo "Preparing network and role assignments before creating AKS..."
  terraform -chdir="$TF_DIR" apply -auto-approve ${ROUTE_ARGS[@]+"${ROUTE_ARGS[@]}"} \
    -target=azurerm_role_assignment.aks_network_contributor \
    -target=azurerm_role_assignment.controller_network_contributor
  echo "Allowing Azure role assignments to propagate before cluster creation..."
  sleep 90
fi

echo "Provisioning the VNet, AKS cluster, firewall prerequisites, and identity..."
terraform -chdir="$TF_DIR" apply -auto-approve ${ROUTE_ARGS[@]+"${ROUTE_ARGS[@]}"}

RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw resource_group_name)
CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw cluster_name)
CONTROLLER_CLIENT_ID=$(terraform -chdir="$TF_DIR" output -raw controller_identity_client_id)

echo "Connecting kubectl to $CLUSTER_NAME..."
az aks get-credentials \
  --resource-group "$RESOURCE_GROUP" \
  --name "$CLUSTER_NAME" \
  --overwrite-existing

echo "Installing the Azure Firewall Controller..."
helm upgrade --install azfw-controller \
  oci://mcr.microsoft.com/firewall/charts/azurefirewall-controller \
  --namespace "$CONTROLLER_NAMESPACE" \
  --version "$CONTROLLER_VERSION" \
  --set "azfwController.podIdentity.clientID=$CONTROLLER_CLIENT_ID" \
  --create-namespace \
  --wait \
  --timeout 20m

for crd in \
  azurefirewalls.firewall.networking.azure.io \
  securitypolicies.firewall.networking.azure.io \
  securitypolicyattachments.firewall.networking.azure.io; do
  deadline=$((SECONDS + 600))
  until kubectl get crd "$crd" >/dev/null 2>&1; do
    if (( SECONDS >= deadline )); then
      echo "Timed out waiting for controller CRD $crd." >&2
      exit 1
    fi
    sleep 10
  done
done

echo "Creating the controller-managed Azure Firewall..."
kubectl apply -f - <<EOF
apiVersion: firewall.networking.azure.io/v1alpha1
kind: AzureFirewall
metadata:
  name: ${FIREWALL_NAME}
  namespace: ${DEMO_NAMESPACE}
spec:
  data:
    subnetId: $(terraform -chdir="$TF_DIR" output -raw firewall_subnet_id)
    ipAddresses:
      - $(terraform -chdir="$TF_DIR" output -raw firewall_public_ip_id)
  management:
    subnetId: $(terraform -chdir="$TF_DIR" output -raw firewall_management_subnet_id)
    ipAddress: $(terraform -chdir="$TF_DIR" output -raw firewall_management_public_ip_id)
EOF

kubectl wait \
  --for=jsonpath='{.status.conditions[?(@.type=="Deployment")].reason}'=Ready \
  "azurefirewall/$FIREWALL_NAME" \
  --namespace "$DEMO_NAMESPACE" \
  --timeout=45m

FIREWALL_PRIVATE_IP=$(kubectl get "azurefirewall/$FIREWALL_NAME" \
  --namespace "$DEMO_NAMESPACE" \
  -o jsonpath='{.status.firewallResourceInfo.privateIPAddress}')
if [[ ! "$FIREWALL_PRIVATE_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
  echo "Azure Firewall did not report a valid private IPv4 address: $FIREWALL_PRIVATE_IP" >&2
  exit 1
fi

echo "Routing AKS subnet egress through the ready firewall at $FIREWALL_PRIVATE_IP..."
terraform -chdir="$TF_DIR" apply -auto-approve \
  -var="enable_firewall_route=true" \
  -var="firewall_private_ip=$FIREWALL_PRIVATE_IP"

kubectl wait --for=condition=Ready nodes --all --timeout=10m
kubectl apply -f "$SCRIPT_DIR/kubernetes-manifests/security-policy.yaml"
kubectl apply -f "$SCRIPT_DIR/kubernetes-manifests/test-pod.yaml"
kubectl apply -f - <<EOF
apiVersion: firewall.networking.azure.io/v1alpha1
kind: SecurityPolicyAttachment
metadata:
  name: afc-demo-attachment
  namespace: ${DEMO_NAMESPACE}
spec:
  securityPolicyRefs:
    - name: afc-demo-policy
      namespace: ${DEMO_NAMESPACE}
  firewallRef:
    name: ${FIREWALL_NAME}
    namespace: ${DEMO_NAMESPACE}
  aksWorkloadSubnets:
    - $(terraform -chdir="$TF_DIR" output -raw aks_subnet_id)
EOF

kubectl wait \
  --for=jsonpath='{.status.conditions[?(@.type=="Deployment")].reason}'=Ready \
  securitypolicyattachment/afc-demo-attachment \
  --namespace "$DEMO_NAMESPACE" \
  --timeout=30m
kubectl wait \
  --for=condition=Ready pod/developer-pod \
  --namespace "$DEMO_NAMESPACE" \
  --timeout=5m

echo "Deployment complete. Test selected pod egress using the commands in README.md."
