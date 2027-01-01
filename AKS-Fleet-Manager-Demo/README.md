# AKS Fleet Manager Demo

A comprehensive demonstration of Azure Kubernetes Service (AKS) Fleet Manager capabilities, showcasing multi-cluster orchestration, resource propagation, and centralized management.

## 📋 Overview

This demo deploys an AKS Fleet Manager with **six AKS member clusters** organised by environment across different Azure regions, demonstrating key fleet management capabilities including:

- **Multi-cluster orchestration**: Manage multiple AKS clusters as a single fleet
- **Resource propagation**: Deploy applications across multiple clusters from a single point
- **Cluster resource placement**: Control where resources are deployed using sophisticated placement policies
- **Multi-cluster services**: Enable service discovery across member clusters
- **Update management**: Coordinate Kubernetes upgrades across all fleet members
- **Resource overrides**: Customize resource configurations per cluster
- **Dynamic fleet membership**: Connect existing standalone clusters to the fleet (demonstrated with dev-2)

## 🏗️ Architecture

```mermaid
flowchart TB
    subgraph fleet["AKS Fleet Manager · northeurope"]
        direction LR
        hub["Hub cluster<br/>resource placement · multi-cluster services"]
        strategy["Update strategy<br/>staged-upgrades"]
    end

    subgraph we["swedencentral · vnet-fleet-1-demo"]
        direction LR
        dev1["aks-dev-1-demo"]
        acc1["aks-acc-1-demo"]
        prod1["aks-prod-1-demo"]
    end

    subgraph ne["northeurope · vnet-fleet-2-demo"]
        direction LR
        subgraph ne_members[" "]
            direction LR
            acc2["aks-acc-2-demo"]
            prod2["aks-prod-2-demo"]
        end
        dev2["aks-dev-2-demo<br/>⚠️ standalone"]
    end

    law[("Log Analytics · Container Insights")]

    fleet -- "fleet members" --> we
    fleet -- "fleet members" --> ne_members
    fleet -. "connect-cluster.sh" .-> dev2
    we & ne -. "monitoring" .-> law

    classDef standalone stroke-dasharray: 5 5
    class dev2 standalone
    style ne_members fill:none,stroke:none
```

Fleet members are placed in update groups, and the `staged-upgrades` strategy
rolls upgrades through them in order:

```mermaid
flowchart LR
    dev["Stage: dev<br/>aks-dev-1-demo<br/>(+ aks-dev-2-demo once connected)"]
    acc["Stage: acc<br/>aks-acc-1-demo<br/>aks-acc-2-demo"]
    gate{{"✋ Approval gate"}}
    prod["Stage: prod<br/>aks-prod-1-demo<br/>aks-prod-2-demo"]

    dev -- "wait 5 min" --> acc -- "wait 15 min" --> gate --> prod
```

## 📁 Project Structure

```
AKS-Fleet-Manager-Demo/
├── terraform/                    # Terraform infrastructure
│   ├── main.tf                  # Fleet, clusters, networking, monitoring, RBAC, update strategy
│   ├── variables.tf             # Regions, names, and Kubernetes versions
│   ├── outputs.tf               # Names used by the scripts
│   ├── providers.tf             # azurerm + azapi providers
│   └── terraform.tfvars.example # Example variable values
├── deploy.sh                     # Infrastructure deployment script
├── deploy-samples.sh             # Sample applications deployment
├── connect-cluster.sh            # Connect standalone cluster to fleet
├── update-run.sh                 # Create/approve/monitor/stop Fleet update runs
├── cleanup.sh                    # Resource cleanup script
├── commands.sh                   # Useful commands reference
├── README.md                     # This file
└── kubernetes-manifests/         # K8s sample manifests
    ├── 00-cluster-resource-placement.yaml
    ├── 01-namespace.yaml
    ├── 02-nginx-deployment.yaml
    ├── 03-pickn-placement.yaml
    ├── 04-resource-override.yaml
    └── 05-multi-cluster-service.yaml
```

## 🚀 Prerequisites

Before running this demo, ensure you have:

1. **Azure CLI** (version 2.50.0 or later) with the `fleet` extension
   ```bash
   az --version
   az extension add --name fleet --upgrade
   ```

2. **Terraform** (version 1.6 or later)
   ```bash
   terraform version
   ```

3. **kubectl** (version 1.28 or later)
   ```bash
   kubectl version --client
   ```

4. **Azure Subscription** with sufficient permissions to create:
   - AKS Fleet Manager
   - AKS clusters
   - Virtual networks
   - Log Analytics workspace
   - Role assignments (Owner or User Access Administrator on the subscription)

5. **Resource Providers** registered:
   ```bash
   az provider register --namespace Microsoft.ContainerService
   az provider register --namespace Microsoft.Network
   az provider register --namespace Microsoft.OperationalInsights
   ```

## 🎯 Quick Start

### 1. Clone and Navigate
```bash
cd AKS-Fleet-Manager-Demo
```

### 2. Review Configuration
Optionally copy the example variables file and edit it. `terraform.tfvars` is gitignored:

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

The variables (defaults in [terraform/variables.tf](terraform/variables.tf)) let you customize:
- Azure regions for the fleet and the two cluster sites
- Resource group and environment name
- `kubernetes_version` (deployed to every cluster) and `target_kubernetes_version`
  (used by the upgrade lab). Both must be available in your regions:
  `az aks get-versions --location swedencentral --output table`

### 3. Deploy Infrastructure
```bash
./deploy.sh
```

This script uses the active Azure CLI subscription and will:
- Run `terraform init` and `terraform apply` in [terraform/](terraform/)
- Create a resource group, Log Analytics workspace, and one VNet per site
- Deploy Fleet Manager with a hub cluster
- Deploy **six AKS clusters** organised by environment:
  - **Dev**: `aks-dev-1-demo` (fleet member) + `aks-dev-2-demo` (standalone)
  - **ACC**: `aks-acc-1-demo` + `aks-acc-2-demo` (both fleet members)
  - **Prod**: `aks-prod-1-demo` + `aks-prod-2-demo` (both fleet members)
- Register 5 clusters with the fleet in the `dev`, `acc`, and `prod` update groups
  (dev-2 excluded for the connection demo)
- Create the `staged-upgrades` update strategy (dev → acc → prod with an approval gate)
- Assign the **Azure Kubernetes Fleet Manager RBAC Cluster Admin** role on the fleet
  to the identity running Terraform
- Configure kubectl contexts (`fleet-hub` plus one per cluster)

**Expected time:** 20-25 minutes

### 4. Deploy Sample Applications
```bash
./deploy-samples.sh
```

This deploys:
- Demo namespace propagated to all clusters
- NGINX application with PickAll placement
- Redis application with PickN placement
- Multi-cluster service example

### 5. Verify Deployment

Switch to fleet hub context:
```bash
kubectl config use-context fleet-hub
```

Check member clusters:
```bash
kubectl get memberclusters
```

View resource placements:
```bash
kubectl get clusterresourceplacement
```

Check resources in member clusters:
```bash
# Dev Cluster 1
kubectl get pods -n fleet-demo --context aks-dev-1-demo

# ACC Cluster 1
kubectl get pods -n fleet-demo --context aks-acc-1-demo

# Prod Cluster 1
kubectl get pods -n fleet-demo --context aks-prod-1-demo
```

## 🚦 Staged Upgrades with Update Strategies

All clusters are deployed on `kubernetes_version` and the fleet members are placed
in the `dev`, `acc`, and `prod` update groups. The reusable `staged-upgrades`
strategy updates those groups in order, waits five minutes after dev and fifteen
minutes after acc, then pauses for manual approval before production.

Cluster auto-upgrade is disabled and the node OS upgrade channel is set to `None`
so Fleet update runs are the only thing that upgrades the clusters. Terraform
ignores later `kubernetes_version` drift, so re-running `terraform apply` after an
upgrade does not try to downgrade the clusters.

If you connect `aks-dev-2-demo` with `connect-cluster.sh`, it joins the `dev`
update group and is upgraded in the first stage.

### Create and monitor update runs

Create a full Kubernetes version and node image run, respectively:

```bash
./update-run.sh create demo-full-upgrade full
./update-run.sh create demo-node-image node-image
```

The full run defaults to the configured `target_kubernetes_version`; pass a
different supported version as the final argument when needed. Monitor a run
with:

```bash
./update-run.sh monitor demo-full-upgrade
```

The JSON response shows stage and group progress. The run proceeds through dev
and acc, waits the configured intervals, then reports a pending approval
for prod. Before approving, expect the run output to show:

```text
dev: complete
acc: complete
prod approval gate: Pending
```

To find pending gates:

```bash
az fleet gate list \
  --resource-group "$(terraform -chdir=terraform output -raw resource_group_name)" \
  --fleet-name "$(terraform -chdir=terraform output -raw fleet_name)" \
  --state Pending \
  --output table
```

Approve the pending gate by its gate name from the list:

```bash
./update-run.sh approve demo-full-upgrade <gate-name>
```

Alternatively, approve the pending request from the Fleet Manager's
**Multi-cluster update** page in the Azure portal. The run then continues to prod.
Repeat `monitor` to see the resulting stage states.

Stop a run or skip a stage/group when needed:

```bash
./update-run.sh stop demo-full-upgrade
./update-run.sh skip demo-full-upgrade Stage:prod
./update-run.sh skip demo-full-upgrade Group:acc
```

Do not start a second run while another one is active against the same Fleet.

## 🎓 Demo Scenarios

### Scenario 1: Resource Propagation (PickAll)

Demonstrates deploying resources to all member clusters.

```bash
# Apply from fleet hub
kubectl config use-context fleet-hub
kubectl apply -f kubernetes-manifests/01-namespace.yaml
kubectl apply -f kubernetes-manifests/02-nginx-deployment.yaml
kubectl apply -f kubernetes-manifests/00-cluster-resource-placement.yaml

# Verify propagation
kubectl get clusterresourceplacement demo-app-placement
kubectl describe clusterresourceplacement demo-app-placement

# Check on member clusters
kubectl get pods -n fleet-demo --context aks-dev-1-demo
kubectl get pods -n fleet-demo --context aks-acc-1-demo
kubectl get pods -n fleet-demo --context aks-prod-1-demo
```

**Key Learning:** Resources defined once on the hub are automatically propagated to all matching member clusters.

### Scenario 2: Selective Placement (PickN)

Demonstrates deploying resources to a specific number of clusters.

```bash
# Apply PickN placement
kubectl apply -f kubernetes-manifests/03-pickn-placement.yaml

# Check which cluster was selected
kubectl describe clusterresourceplacement pickn-demo-placement
```

**Key Learning:** Fleet Manager can intelligently select optimal clusters based on capacity and health.

### Scenario 3: Resource Override

Demonstrates customizing resource configurations per cluster.

```bash
# Label clusters
kubectl label membercluster <member1-name> environment=production
kubectl label membercluster <member2-name> environment=development

# Apply override
kubectl apply -f kubernetes-manifests/04-resource-override.yaml

# Verify different replica counts
kubectl get deployment nginx-demo -n fleet-demo --context aks-prod-1-demo
kubectl get deployment nginx-demo -n fleet-demo --context aks-dev-1-demo
```

**Key Learning:** Override policies allow customization while maintaining centralized management.

### Scenario 4: Multi-Cluster Services

Demonstrates service discovery across clusters.

```bash
# Deploy multi-cluster service
kubectl apply -f kubernetes-manifests/05-multi-cluster-service.yaml

# Check ServiceExport
kubectl get serviceexport -n multi-cluster-svc

# Verify service in member clusters
kubectl get svc backend-service -n multi-cluster-svc --context aks-dev-1-demo
kubectl get svc backend-service -n multi-cluster-svc --context aks-prod-1-demo
```

**Key Learning:** Services can be discovered and consumed across cluster boundaries.

### Scenario 5: Connect Standalone Cluster to Fleet

Demonstrates adding an existing AKS cluster to a Fleet Manager. The demo includes a Dev cluster (`aks-dev-2-demo`) that is **not connected** to the fleet during initial deployment.

**Why this matters:** In real-world scenarios, you often have existing AKS clusters that need to be gradually onboarded to a Fleet Manager for centralized management.

#### Automatic Connection (Using Helper Script)

The easiest way to connect the standalone cluster:

```bash
# Connect dev-2 cluster to the fleet
./connect-cluster.sh rg-aks-fleet-demo-01

# Or specify cluster name explicitly
./connect-cluster.sh rg-aks-fleet-demo-01 aks-dev-2-demo
```

The script will:
- Find the Fleet Manager in the resource group
- Detect standalone clusters not yet connected
- Create the fleet membership
- Verify the connection

#### Manual Connection (Step-by-Step)

For learning purposes, connect the cluster manually:

```bash
# 1. Get the resource group name (from deployment outputs)
RESOURCE_GROUP="rg-aks-fleet-demo-01"

# 2. Get the Fleet Manager name
FLEET_NAME=$(az fleet list --resource-group $RESOURCE_GROUP --query "[0].name" -o tsv)

# 3. Get the standalone cluster resource ID
CLUSTER_RESOURCE_ID=$(az aks show \
  --name aks-dev-2-demo \
  --resource-group $RESOURCE_GROUP \
  --query id -o tsv)

# 4. Create fleet membership
az fleet member create \
  --fleet-name $FLEET_NAME \
  --resource-group $RESOURCE_GROUP \
  --name aks-dev-2-demo-member \
  --member-cluster-id $CLUSTER_RESOURCE_ID

# 5. Verify the connection
az fleet member list \
  --fleet-name $FLEET_NAME \
  --resource-group $RESOURCE_GROUP \
  --output table

# 6. Check from fleet hub
kubectl config use-context fleet-hub
kubectl get memberclusters
```

#### Test Resource Propagation to New Member

After connecting dev-2, test that resources propagate correctly:

```bash
# The existing PickAll placement should now include dev-2
kubectl get clusterresourceplacement demo-app-placement -o yaml

# Verify resources deployed to dev-2
kubectl get pods -n fleet-demo --context aks-dev-2-demo

# If not yet deployed, apply placement again
kubectl apply -f kubernetes-manifests/00-cluster-resource-placement.yaml
```

**Key Learning:** Fleet Manager automatically propagates existing ClusterResourcePlacements to newly joined members that match the placement criteria.

## 🔍 Key Concepts

### ClusterResourcePlacement (CRP)

Controls how resources are distributed across member clusters:

- **PickAll**: Deploy to all matching clusters
- **PickN**: Deploy to N specific clusters
- **PickFixed**: Deploy to explicitly named clusters

### Placement Policies

Fine-grained control over resource placement:

```yaml
policy:
  placementType: PickAll
  affinity:
    clusterAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        clusterSelectorTerms:
          - labelSelector:
              matchLabels:
                region: eastus
```

### Resource Overrides

Customize resources per cluster without duplicating manifests:

```yaml
overrideRules:
  - clusterSelector:
      clusterSelectorTerms:
        - labelSelector:
            matchLabels:
              environment: production
    jsonPatchOverrides:
      - op: replace
        path: /spec/replicas
        value: 5
```

## 📊 Monitoring and Observability

### View Fleet Status
```bash
# Fleet hub components
kubectl get all -n fleet-system

# Placement status
kubectl get clusterresourceplacement -o wide

# Member cluster health
kubectl get membercluster -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[0].status
```

### Azure Monitor Integration

All clusters are integrated with Azure Monitor:

```bash
# Query logs via Azure CLI
az monitor log-analytics query \
  --workspace <workspace-id> \
  --analytics-query "KubePodInventory | where Namespace == 'fleet-demo'"
```

## 🛠️ Troubleshooting

### RBAC Access Denied

**Error:** `User does not have access to the resource in Azure. Update role assignment to allow access.`

**Solution:** Terraform assigns the role to the identity that ran `deploy.sh`.
For other users, assign it manually (role assignments can take a few minutes to apply):
```bash
az role assignment create \
  --assignee $(az ad signed-in-user show --query id -o tsv) \
  --role "18ab4d3d-a1bf-4477-8ad9-8359bc988f69" \
  --scope $(az fleet show --resource-group rg-aks-fleet-demo --name <fleet-name> --query id -o tsv)
```

### Resources Not Propagating

1. Check CRP status:
   ```bash
   kubectl describe clusterresourceplacement <name>
   ```

2. Verify member cluster health:
   ```bash
   kubectl get membercluster
   ```

3. Check fleet-system logs:
   ```bash
   kubectl logs -n fleet-system deployment/fleet-controller-manager -f
   ```

### Member Cluster Not Joining

1. Verify cluster is running:
   ```bash
   az aks show --resource-group rg-aks-fleet-demo --name <cluster-name>
   ```

2. Check fleet membership:
   ```bash
   az fleet member list --fleet-name <fleet-name> --resource-group rg-aks-fleet-demo
   ```

### Context Issues

Reset kubectl contexts:
```bash
# Re-get credentials
az fleet get-credentials --resource-group rg-aks-fleet-demo --name <fleet-name>
az aks get-credentials --resource-group rg-aks-fleet-demo --name <cluster-name>

# List contexts
kubectl config get-contexts
```

## 🧹 Cleanup

To remove all resources:

```bash
./cleanup.sh
```

This will:
- Ask for confirmation
- Remove the dev-2 fleet membership if it was added with `connect-cluster.sh`
- Run `terraform destroy` (Fleet Manager, all clusters, networking, monitoring)
- Remove the `fleet-hub` and cluster kubeconfig contexts, clusters, and users
- Delete local Terraform state and the `.terraform` provider folder

## 📚 Additional Resources

- [AKS Fleet Manager Documentation](https://learn.microsoft.com/azure/kubernetes-fleet/)
- [Kubernetes Fleet API](https://github.com/Azure/fleet)
- [Multi-Cluster Services](https://learn.microsoft.com/azure/kubernetes-fleet/concepts-multicluster-service)
- [Update Orchestration](https://learn.microsoft.com/azure/kubernetes-fleet/update-orchestration)

## 💡 Use Cases

1. **Multi-Region Deployments**: Deploy applications across geographic regions for high availability
2. **Environment Management**: Separate dev, staging, and production clusters with centralized control
3. **Compliance and Governance**: Enforce policies across all clusters from a single point
4. **Disaster Recovery**: Maintain synchronized workloads across regions for failover scenarios
5. **Cost Optimization**: Intelligently distribute workloads based on cluster capacity and cost

## 🤝 Contributing

Feel free to submit issues or pull requests to improve this demo.

## 📄 License

This demo is provided as-is for educational purposes.

---

**Created:** December 2025  
**Maintained by:** Cloud Architecture Team
