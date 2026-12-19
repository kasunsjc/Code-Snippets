#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TF_DIR="$SCRIPT_DIR/terraform"
DEMO_NAMESPACE=default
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
az provider register --namespace Microsoft.OperationalInsights --wait

terraform -chdir="$TF_DIR" init -input=false

TF_STATE=""
if [[ -f "$TF_DIR/terraform.tfstate" ]]; then
  TF_STATE=$(terraform -chdir="$TF_DIR" state list)
fi

if ! grep -Fqx 'azurerm_kubernetes_cluster.this' <<<"$TF_STATE"; then
  echo "Creating identities and role assignments before the hub, spoke, and AKS..."
  terraform -chdir="$TF_DIR" apply -auto-approve \
    -target=azurerm_role_assignment.aks_spoke_vnet \
    -target=azurerm_role_assignment.aks_route_table \
    -target=azurerm_role_assignment.controller_hub \
    -target=azurerm_role_assignment.controller_spoke_vnet
  echo "Allowing Azure role assignments to propagate before cluster creation..."
  sleep 90
fi

echo "Provisioning the hub firewall, spoke network, peering, UDR, and AKS..."
terraform -chdir="$TF_DIR" apply -auto-approve

SPOKE_RESOURCE_GROUP=$(terraform -chdir="$TF_DIR" output -raw spoke_resource_group_name)
CLUSTER_NAME=$(terraform -chdir="$TF_DIR" output -raw cluster_name)
CONTROLLER_CLIENT_ID=$(terraform -chdir="$TF_DIR" output -raw controller_identity_client_id)
FIREWALL_ID=$(terraform -chdir="$TF_DIR" output -raw firewall_id)
AKS_SUBNET_ID=$(terraform -chdir="$TF_DIR" output -raw aks_subnet_id)

echo "Connecting kubectl to $CLUSTER_NAME..."
az aks get-credentials \
  --resource-group "$SPOKE_RESOURCE_GROUP" \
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

echo "Attaching the security policy to the existing hub firewall..."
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
    id: ${FIREWALL_ID}
  aksWorkloadSubnets:
    - ${AKS_SUBNET_ID}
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
