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

```
┌──────────────────────────────────────────────────────────────────┐
│                   AKS Fleet Manager (Hub)                        │
│                                                                  │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │  ClusterResourcePlacement Controller                      │   │
│  │  Multi-cluster Service Discovery                         │   │
│  │  Update Orchestration                                    │   │
│  └──────────────────────────────────────────────────────────┘   │
└─────┬──────────┬──────────┬──────────┬──────────┬───────────────┘
      │          │          │          │          │
┌─────▼────┐ ┌──▼───────┐ ┌▼────────┐ ┌▼────────┐ ┌▼────────┐
│ Dev 1    │ │ ACC 1    │ │ ACC 2   │ │ Prod 1  │ │ Prod 2  │
│(W.Europe)│ │(W.Europe)│ │(N.Europe│ │(W.Europe│ │(N.Europe│
│ ✅ Fleet  │ │ ✅ Fleet  │ │ ✅ Fleet │ │ ✅ Fleet │ │ ✅ Fleet │
└──────────┘ └──────────┘ └─────────┘ └─────────┘ └─────────┘

┌──────────┐
│ Dev 2    │  ⚠️ Standalone (not in fleet)
│(N.Europe)│  → Use connect-cluster.sh to join
│ ⚠️ Alone  │
└──────────┘
```

## 📁 Project Structure

```
AKS-Fleet-Manager-Demo/
├── main.bicep                    # Main infrastructure template
├── main.bicepparam               # Deployment parameters
├── deploy.sh                     # Infrastructure deployment script
├── deploy-samples.sh             # Sample applications deployment
├── connect-cluster.sh            # Connect standalone cluster to fleet
├── cleanup.sh                    # Resource cleanup script
├── commands.sh                   # Useful commands reference
├── README.md                     # This file
├── modules/                      # Bicep modules
│   ├── fleet-manager.bicep      # Fleet Manager resource
│   ├── fleet-member.bicep       # Fleet membership configuration
│   ├── aks-member.bicep         # AKS member cluster
│   ├── vnet.bicep               # Virtual network
│   ├── fleet-rbac.bicep         # Fleet RBAC role assignments
│   └── log-analytics.bicep      # Monitoring workspace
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

1. **Azure CLI** (version 2.50.0 or later)
   ```bash
   az --version
   ```

2. **kubectl** (version 1.28 or later)
   ```bash
   kubectl version --client
   ```

3. **Azure Subscription** with sufficient permissions to create:
   - AKS Fleet Manager
   - AKS clusters
   - Virtual networks
   - Log Analytics workspace

4. **Resource Providers** registered:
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
Edit [main.bicepparam](main.bicepparam) to customize:
- Azure regions for deployment
- Environment name
- Resource tags

### 3. Deploy Infrastructure
```bash
./deploy.sh
```

This script will:
- Create a resource group
- Deploy Fleet Manager with hub cluster
- Deploy **six AKS clusters** organised by environment:
  - **Dev**: `aks-dev-1-demo` (fleet member) + `aks-dev-2-demo` (standalone)
  - **ACC**: `aks-acc-1-demo` + `aks-acc-2-demo` (both fleet members)
  - **Prod**: `aks-prod-1-demo` + `aks-prod-2-demo` (both fleet members)
- Configure networking and monitoring
- Register 5 clusters with the fleet (dev-2 excluded for connection demo)
- Configure kubectl contexts

**Expected time:** 20-25 minutes

### 4. Assign RBAC Permissions
After deployment, assign the Fleet Manager admin role to access the hub cluster:

```bash
./assign-fleet-rbac.sh
```

This assigns the **Azure Kubernetes Fleet Manager RBAC Cluster Admin** role to your user account.

**Alternative: Assign during deployment**
```bash
# Get your Object ID
USER_OBJECT_ID=$(az ad signed-in-user show --query id -o tsv)

# Deploy with RBAC
az deployment sub create \
  --location eastus \
  --template-file main.bicep \
  --parameters main.bicepparam \
  --parameters principalId=$USER_OBJECT_ID
```

### 5. Deploy Sample Applications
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

## 🚦 Terraform Staged Upgrade Lab

This optional lab is separate from the Bicep deployment above. It uses Terraform
to create a Fleet Manager and three small AKS member clusters, grouped and
tagged as `dev`, `staging`, and `prod`. The reusable `staged-upgrades` strategy
updates those groups in order, waits five minutes after dev and fifteen minutes
after staging, then pauses for manual approval before production.

The default Kubernetes versions in `terraform/variables.tf` are examples.
Before applying, choose an older Kubernetes version and a newer target version
that are both currently available in your selected region. Check
`az aks get-versions --location eastus --output table` and override the defaults
with `-var="kubernetes_version=..."` and
`-var="target_kubernetes_version=..."` as needed.

### Deploy the upgrade lab

Install Terraform and the latest Azure CLI Fleet extension, then authenticate
to the subscription where the resources should be created:

```bash
az login
az extension add --name fleet
az extension update --name fleet
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"

terraform -chdir=terraform init
terraform -chdir=terraform apply
```

The apply creates a resource group, Fleet Manager, three AKS clusters, three
Fleet members, and the staged update strategy. Terraform outputs the resource
group name, fleet name, strategy name, and default target Kubernetes version.
The clusters use one system node each; provisioning typically takes several
minutes and incurs Azure charges.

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
and staging, waits the configured intervals, then reports a pending approval
for prod. Before approving, expect the run output to show:

```text
dev: complete
staging: complete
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
./update-run.sh skip demo-full-upgrade Group:staging
```

Do not start a second run while another one is active against the same Fleet.
When finished, remove only the Terraform lab resources with:

```bash
terraform -chdir=terraform destroy
```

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

**Solution:**
```bash
# Run the RBAC assignment script
./assign-fleet-rbac.sh

# Or assign manually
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
- Delete the resource group (Fleet Manager + all member clusters)
- Remove virtual networks and associated resources
- Clean up kubectl contexts

**Note:** Resource deletion is initiated in the background and may take several minutes to complete.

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
