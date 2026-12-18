# Azure Firewall for Containers on AKS

Demonstrate Kubernetes-managed Azure Firewall egress rules for selected AKS pods.

## Overview

Azure Firewall for Containers is a public preview that uses the Azure Firewall Controller to translate Kubernetes custom resources into Azure Firewall configuration. This demo allows selected pods to reach Microsoft and Google HTTPS destinations and denies other HTTPS destinations.

```text
AKS pod (role=developer) ──► AKS subnet route ──► Azure Firewall
                                           SecurityPolicyAttachment
                                           └─ SecurityPolicy
                                              ├─ allow *.microsoft.com:443
                                              └─ allow *.google.com:443
```

The demo applies only the sample workload, security policy, and policy attachment. It does not create or modify Azure infrastructure, install the controller, or change subnet routing.

## Prerequisites

- Preview access to Azure Firewall for Containers and a supported Azure public cloud region. Check the [official deployment guide](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers) for current regions and preview requirements.
- A connected AKS cluster using Azure CNI in a custom virtual network. Azure CNI Overlay is not supported.
- The Azure Firewall Controller installed, its CRDs ready, and an Azure Firewall configured by the controller or an existing Firewall Policy-backed firewall.
- The AKS workload subnet already routed through the firewall with required AKS and `*.afc.azure.com` outbound rules in place.
- `kubectl` connected to the intended cluster and Bash.

> **Important:** Configure and verify the firewall route before attaching a security policy. The first attachment disables pod SNAT so the firewall can inspect pod IPs; applying an attachment without routing can interrupt pod egress. Use an isolated evaluation cluster and follow the official guide's rollback instructions.

Each cluster supports only one security policy attachment and one Azure Firewall, and each firewall supports only one cluster. This preview inspects IPv4 pod egress only.

## Deploy

Create the firewall and configure routing by following the [official deployment guide](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers). The guide's sample firewall resource is named `example-firewall` in the `default` namespace. If you choose a different name or namespace, set the corresponding environment variables below.

Find the AKS subnet resource ID:

```bash
az network vnet subnet show \
  --resource-group "$RESOURCE_GROUP" \
  --vnet-name "$VNET_NAME" \
  --name "$AKS_SUBNET_NAME" \
  --query id -o tsv
```

Apply the demo resources after replacing the placeholder with that subnet ID:

```bash
export AKS_SUBNET_ID='<AKS-subnet-resource-ID>'
# Optional if your AzureFirewall resource uses different metadata:
export AZURE_FIREWALL_NAME='example-firewall'
export AZURE_FIREWALL_NAMESPACE='default'

./AKS-Azure-Firewall-Containers/deploy.sh
```

The script applies a security policy selecting pods labeled `role=developer`, creates the test pod, and attaches the policy to the firewall and AKS subnet.

## Test egress

Wait for the policy attachment to report `Deployment` reason `Ready`, then test from the selected pod:

```bash
kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.microsoft.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.google.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.bing.com
```

The Microsoft and Google requests should be allowed; the Bing request should be denied by the sample application rules. A connection error alone does not confirm which firewall rule handled traffic. Allow time for policy convergence and review Azure Firewall logs if results differ.

## Clean up

```bash
./AKS-Azure-Firewall-Containers/cleanup.sh
```

Cleanup removes only the demo's policy attachment, policy, and test pod. It does not uninstall the controller or delete the firewall, route table, public IPs, identity, or other Azure resources. Restore any network configuration you changed using the official guide's rollback procedure.

## Files

```text
AKS-Azure-Firewall-Containers/
├── README.md
├── deploy.sh
├── cleanup.sh
└── kubernetes-manifests/
    ├── security-policy.yaml
    └── test-pod.yaml
```
