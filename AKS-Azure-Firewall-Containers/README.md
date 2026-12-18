# Azure Firewall for Containers on AKS

Provision a dedicated Azure network and AKS cluster, route pod egress through Azure Firewall, and enforce Kubernetes-managed firewall rules.

## What this demo provisions

The demo creates a dedicated resource group and virtual network for the evaluation. AKS uses Azure CNI with pod addresses from the custom VNet; Azure CNI Overlay is not used.

```text
Azure resource group
├── VNet (10.224.0.0/12)
│   ├── AKS subnet (10.224.0.0/16)
│   │   └── AKS (Azure CNI, OIDC, workload identity)
│   ├── AzureFirewallSubnet (10.225.0.0/26)
│   └── AzureFirewallManagementSubnet (10.225.1.0/26)
├── Firewall data-plane and management public IPs
├── User-assigned identities and role assignments
└── Firewall route table (associated only after firewall readiness)
```

Terraform creates the Azure infrastructure and identity prerequisites. The deployment script installs the Azure Firewall Controller, creates the firewall through its Kubernetes `AzureFirewall` resource, waits for it to be ready, and only then associates the route table with the AKS subnet. It then attaches the sample security policy and test workload.

> **Cost and preview warning:** This deploys AKS and a controller-managed Azure Firewall (Premium by default in the [current preview guide](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers#preview-limitations)), which incur ongoing Azure charges. It is for an isolated evaluation environment, not production. Delete the deployment when finished.

## Prerequisites

- An Azure subscription with access to Azure Firewall for Containers public preview and a supported region. Check the [official deployment guide](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers) for current regions and preview availability.
- Azure CLI (`az login` completed), Terraform 1.6+, `kubectl`, Helm 3, and Bash.
- Permissions to create AKS, networking and managed identity resources, and assign `Network Contributor` roles at the demo resource-group/subnet scopes.

## Deploy everything

Optionally customize the defaults in Terraform variables. Copy the example file to Terraform's ignored `terraform.tfvars` path and edit it:

```bash
cp AKS-Azure-Firewall-Containers/terraform/terraform.tfvars.example \
  AKS-Azure-Firewall-Containers/terraform/terraform.tfvars
```

Choose a supported region and a VM size available to your subscription. Then run from the repository root:

```bash
./AKS-Azure-Firewall-Containers/deploy.sh
```

If you started a deployment from an earlier revision of this demo, inspect `terraform plan` before rerunning: the AKS control-plane identity now uses a pre-authorized user-assigned identity for custom-VNet access. You may need to clean up and redeploy rather than migrate existing state in place.

The script first creates the network and identity role assignments, pauses for Azure RBAC propagation, then creates the AKS cluster and other infrastructure. It installs the pinned controller chart, provisions the firewall, and applies the subnet route only after the firewall reports `Deployment` reason `Ready`. Initial provisioning can take a while, especially while AKS and Azure Firewall are created. The controller-managed base policy allows required AKS outbound connectivity and HTTPS to `*.afc.azure.com`; if you supply a custom base policy instead, configure equivalent AKS rules before routing. Do not manually attach the policy before the route is configured: the first attachment disables pod SNAT, and missing routing can interrupt pod egress.

The route defaults to disabled in Terraform to preserve bootstrap connectivity. The script's second Terraform apply enables it using the firewall's reported private IP. On repeated deployments it retains the existing association rather than detaching a live route.

To run Terraform manually, first provision the infrastructure with `enable_firewall_route = false`, install the controller, and create/wait for the `AzureFirewall` resource. Then apply Terraform with `enable_firewall_route = true` and `firewall_private_ip` set to the firewall's reported private IP. Deploy the sample policy and attachment only after verifying AKS egress through the firewall.

## Test egress

Wait for the policy attachment and test pod to be ready. From the repository root:

```bash
kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.microsoft.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.google.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.bing.com
```

The policy allows HTTPS to Microsoft and Google subdomains for pods labeled `role=developer`; the Bing request should be denied by the sample application rules. A connection error alone does not confirm which firewall rule handled traffic. Allow time for policy convergence and review Azure Firewall logs if results differ.

## Clean up

From the repository root, run:

```bash
./AKS-Azure-Firewall-Containers/cleanup.sh
```

After you confirm, cleanup removes the policy attachment and pauses 90 seconds for controller SNAT restoration, disables the AKS route, removes the policy/workload/firewall/controller, then runs `terraform destroy`. The pause is a fixed delay, not a check of the controller's SNAT state. Cleanup also removes local Terraform state and the `.terraform` provider cache. The entire dedicated resource group is deleted; do not customize the demo to point at shared resources unless you adapt cleanup first.

## Project structure

```text
AKS-Azure-Firewall-Containers/
├── README.md
├── deploy.sh
├── cleanup.sh
├── terraform/
│   ├── versions.tf
│   ├── variables.tf
│   ├── main.tf
│   ├── outputs.tf
│   └── terraform.tfvars.example
└── kubernetes-manifests/
    ├── security-policy.yaml
    └── test-pod.yaml
```
