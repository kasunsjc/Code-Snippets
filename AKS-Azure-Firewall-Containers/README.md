# Azure Firewall for Containers on AKS (hub-and-spoke)

Use Azure Firewall for Containers (preview) with an **existing, centrally managed Azure Firewall** in a hub network, the way most enterprise landing zones are built. The platform team owns the hub firewall and its base policy in Terraform. The application team manages pod-level egress rules as Kubernetes resources, and the controller translates them into a child Firewall Policy.

## Architecture

```mermaid
flowchart LR
    subgraph spoke["rg-afc-spoke (application team)"]
        crd["SecurityPolicy +<br/>SecurityPolicyAttachment (CRDs)"]
        rt["Route table<br/>0.0.0.0/0 → firewall private IP"]
        subgraph spokevnet["vnet-afc-spoke 10.224.0.0/12"]
            subgraph akssubnet["snet-aks 10.224.0.0/16 — AKS (flat Azure CNI, outboundType UDR)"]
                ctrl["AFC controller (Helm)"]
                pod["developer-pod<br/>role=developer"]
            end
        end
    end

    subgraph hub["rg-afc-hub (platform team)"]
        subgraph hubvnet["vnet-afc-hub 10.0.0.0/16"]
            subgraph fwsubnet["AzureFirewallSubnet 10.0.1.0/26"]
                fw["afw-afc-hub<br/>Azure Firewall (Standard)"]
            end
        end
        base["Base policy (Terraform)<br/>AKS + *.afc.azure.com rules"]
        child["Child policy<br/>(managed by AFC controller)"]
        law["Log Analytics<br/>(firewall rule logs)"]
    end

    internet((Internet))

    crd -->|reconciled by| ctrl
    rt -.->|associated| akssubnet
    ctrl -->|creates/updates| child
    pod -->|egress via UDR + peering| fw
    base -->|inherited by| child
    child -->|applied to| fw
    fw -->|diagnostics| law
    fw --> internet
```

- **Hub:** Azure Firewall (Standard by default), its public IP, a platform-owned base Firewall Policy, and a Log Analytics workspace receiving firewall rule logs.
- **Spoke:** AKS with flat Azure CNI (pods get VNet IPs; Overlay isn't supported) and `outboundType: userDefinedRouting`. A route table sends `0.0.0.0/0` to the hub firewall's private IP, so the cluster has no public egress of its own from the first node boot.
- **Base policy:** Terraform creates the same rules the controller would create for a managed firewall: TCP 443 to the `AzureKubernetesService` service tag, HTTPS to the `AzureKubernetesService` FQDN tag, and HTTPS to `*.afc.azure.com`. The [preview guide](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers) requires these when you bring your own firewall, because the controller never modifies a supplied base policy.
- **Child policy:** When the `SecurityPolicyAttachment` references the firewall by Azure resource ID, the controller creates a child policy inheriting from the base policy and associates it with the firewall. Terraform ignores the firewall's policy association so it doesn't revert this.
- **RBAC:** The AKS identity has `Network Contributor` on the spoke VNet and route table. The controller identity has `Network Contributor` on the hub resource group (to manage the child policy and firewall association) and the spoke VNet (to resolve the workload subnet).

> **Preview and cost warning:** This deploys AKS, Azure Firewall, and Log Analytics, which incur ongoing charges. In the preview, each AKS cluster supports one firewall and **each firewall supports only one cluster**, so a shared hub firewall serving several spokes isn't possible yet. A Standard firewall supports label-based rules. Premium-only IDPS, TLS inspection, and URL filtering require `firewall_sku_tier = "Premium"`. Use an isolated subscription and delete the deployment when finished.

## Prerequisites

- An Azure subscription with access to Azure Firewall for Containers public preview in a [supported region](https://learn.microsoft.com/azure/firewall/deploy-firewall-for-containers#prerequisites). The default is `uksouth`.
- Azure CLI (`az login` completed), Terraform 1.6+, `kubectl`, Helm 3, and Bash 3.2 or later (including macOS system Bash).
- Permissions to create resource groups, networking, AKS, Azure Firewall, Log Analytics, managed identities, and role assignments (for example Owner, or Contributor plus Role Based Access Control Administrator).
- Capacity and quota for `Standard_D4s_v5` or another supported [AKS system node pool size](https://learn.microsoft.com/azure/aks/use-system-pools#system-and-user-node-pools) with at least 4 vCPUs and 4 GB of memory.

## Deploy everything

Set the preview subscription explicitly so that AzureRM and Azure CLI use the same subscription. Use the same subscription when cleaning up:

```bash
export ARM_SUBSCRIPTION_ID='<preview-subscription-id>'
az account set --subscription "$ARM_SUBSCRIPTION_ID"
```

Optionally customize the defaults. Copy the example file to Terraform's ignored `terraform.tfvars` path and edit it:

```bash
cp AKS-Azure-Firewall-Containers/terraform/terraform.tfvars.example \
  AKS-Azure-Firewall-Containers/terraform/terraform.tfvars
```

Then run from the repository root:

```bash
./AKS-Azure-Firewall-Containers/deploy.sh
```

The script:

1. Creates the identities and role assignments, then pauses 90 seconds for Azure RBAC propagation.
2. Applies the hub (firewall, base policy, logs), the spoke VNet, peering, UDR, and the AKS cluster. AKS is created only after the route, peering, and base policy rules exist, because node bootstrap traffic already goes through the hub firewall.
3. Installs the pinned Azure Firewall Controller chart with workload identity.
4. Applies the sample `SecurityPolicy`, a test pod, and a `SecurityPolicyAttachment` whose `firewallRef.id` is the hub firewall's resource ID. It waits for the attachment's `Deployment` condition reason to be `Ready`.

Routing is already in place before the first attachment, which matters because the attachment turns off pod SNAT so the firewall sees pod source IPs.

> **Upgrading from the earlier single-VNet revision:** That revision used a controller-provisioned firewall and different Terraform resource addresses. Run its `cleanup.sh` (or otherwise destroy that deployment and remove its local state) before deploying this version. Don't apply this configuration over the old state.

To verify the hub-spoke routing without creating Azure resources, run the mocked test from the repository root with Terraform 1.7 or later (required only for provider mocking):

```bash
terraform -chdir=AKS-Azure-Firewall-Containers/terraform init -backend=false -input=false
terraform -chdir=AKS-Azure-Firewall-Containers/terraform test -test-directory=offline-tests
```

## Test egress

Wait for the policy attachment and test pod to be ready. Then run:

```bash
kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.microsoft.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.google.com

kubectl exec developer-pod -- \
  curl --connect-timeout 10 --max-time 30 https://www.bing.com
```

The policy allows HTTPS to Microsoft and Google subdomains for pods labeled `role=developer`, and the Bing request should be denied. Rule changes can take a few minutes to converge. A connection error alone doesn't prove which rule handled the traffic. Check the hub firewall logs in Log Analytics (`AZFWApplicationRule` table):

```kusto
AZFWApplicationRule
| where TimeGenerated > ago(30m)
| project TimeGenerated, SourceIp, Fqdn, Action, Policy, RuleCollection, Rule
| order by TimeGenerated desc
```

The `SourceIp` should be the developer pod's IP, not a node IP.

## Clean up

From the repository root, run:

```bash
./AKS-Azure-Firewall-Containers/cleanup.sh
```

After you confirm, cleanup deletes the policy attachment while the controller is still running, so the controller removes its child policy from the hub. It then removes the sample policy, test pod, and controller, runs `terraform destroy` for both resource groups, and removes local Terraform state and the `.terraform` provider cache. If `terraform destroy` reports that the base policy or hub resource group still contains a controller-created child policy, delete that child policy in the hub resource group and rerun the cleanup.

## Project structure

```text
AKS-Azure-Firewall-Containers/
├── README.md
├── deploy.sh
├── cleanup.sh
├── terraform/
│   ├── versions.tf
│   ├── variables.tf
│   ├── main.tf                 # hub (firewall, base policy, logs) and spoke (VNet, UDR, AKS)
│   ├── outputs.tf
│   ├── terraform.tfvars.example
│   └── offline-tests/
└── kubernetes-manifests/
    ├── security-policy.yaml
    └── test-pod.yaml
```
