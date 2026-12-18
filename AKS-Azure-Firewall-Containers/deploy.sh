#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DEMO_NAMESPACE=default
ATTACHMENT_NAME=afc-demo-attachment
POLICY_NAME=afc-demo-policy
FIREWALL_NAME="${AZURE_FIREWALL_NAME:-example-firewall}"
FIREWALL_NAMESPACE="${AZURE_FIREWALL_NAMESPACE:-default}"

if [[ -z "${AKS_SUBNET_ID:-}" ]]; then
  echo "Set AKS_SUBNET_ID to the Azure resource ID of the AKS workload subnet." >&2
  exit 1
fi

if [[ ! "$AKS_SUBNET_ID" =~ ^/subscriptions/[[:xdigit:]-]+/resourceGroups/[A-Za-z0-9._\(\)-]+/providers/Microsoft\.Network/virtualNetworks/[A-Za-z0-9._\(\)-]+/subnets/[A-Za-z0-9._\(\)-]+$ ]]; then
  echo "AKS_SUBNET_ID must be an Azure virtual network subnet resource ID." >&2
  exit 1
fi

for resource_name in "$FIREWALL_NAME" "$FIREWALL_NAMESPACE"; do
  if [[ ! "$resource_name" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]]; then
    echo "Firewall name and namespace must be valid lowercase Kubernetes names." >&2
    exit 1
  fi
done

if ! command -v kubectl >/dev/null 2>&1; then
  echo "kubectl is required but was not found in PATH." >&2
  exit 1
fi

kubectl get crd azurefirewalls.firewall.networking.azure.io >/dev/null
kubectl get crd securitypolicies.firewall.networking.azure.io >/dev/null
kubectl get crd securitypolicyattachments.firewall.networking.azure.io >/dev/null
kubectl get "azurefirewall/$FIREWALL_NAME" --namespace "$FIREWALL_NAMESPACE" >/dev/null

kubectl apply -f "$SCRIPT_DIR/kubernetes-manifests/security-policy.yaml"
kubectl apply -f "$SCRIPT_DIR/kubernetes-manifests/test-pod.yaml"
kubectl apply -f - <<EOF
apiVersion: firewall.networking.azure.io/v1alpha1
kind: SecurityPolicyAttachment
metadata:
  name: ${ATTACHMENT_NAME}
  namespace: ${DEMO_NAMESPACE}
spec:
  securityPolicyRefs:
    - name: ${POLICY_NAME}
      namespace: ${DEMO_NAMESPACE}
  firewallRef:
    name: ${FIREWALL_NAME}
    namespace: ${FIREWALL_NAMESPACE}
  aksWorkloadSubnets:
    - ${AKS_SUBNET_ID}
EOF

kubectl wait \
  --for=jsonpath='{.status.conditions[?(@.type=="Deployment")].reason}'=Ready \
  "securitypolicyattachment/$ATTACHMENT_NAME" \
  --namespace "$DEMO_NAMESPACE" \
  --timeout=30m
kubectl wait \
  --for=condition=Ready pod/developer-pod \
  --namespace "$DEMO_NAMESPACE" \
  --timeout=5m

echo "Demo deployed. Test pod egress with the commands in README.md."
