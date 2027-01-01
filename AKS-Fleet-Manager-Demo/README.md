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
- The `demo-app` namespace with the NGINX application on all members (PickAll, Scenario 1)
- The Redis application on one prod cluster (PickN, Scenario 2)
- The exported backend service on both prod clusters (ServiceExport, Scenario 4)

The per-environment override (Scenario 3) is applied separately. See
[Demo Scenarios](#-demo-scenarios) for what each step shows.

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
kubectl get pods -n demo-app --context aks-dev-1-demo

# ACC Cluster 1
kubectl get pods -n demo-app --context aks-acc-1-demo

# Prod Cluster 1
kubectl get pods -n demo-app --context aks-prod-1-demo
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

The scenarios build on each other and are designed to be run in order from the
Fleet hub (`kubectl config use-context fleet-hub`). `deploy-samples.sh` applies
Scenarios 1, 2 and 4 in one go. Run the commands below to present them step by
step.

| # | Scenario | Fleet feature | Manifest | Targets |
|---|----------|---------------|----------|---------|
| 1 | Deploy once, run everywhere | `ClusterResourcePlacement` (PickAll) | `00`, `01`, `02` | All 5 members |
| 2 | Place a workload on one cluster | `ClusterResourcePlacement` (PickN + affinity) | `03` | 1 prod cluster (northeurope preferred) |
| 3 | Per-environment settings | `ResourceOverride` | `04` | dev = 1, acc = 3, prod = 5 replicas |
| 4 | Publish a service to the fleet | `ServiceExport` | `05` | Both prod clusters |
| 5 | Onboard an existing cluster | `az fleet member create` | `connect-cluster.sh` | `aks-dev-2-demo` |
| 6 | Staged Kubernetes upgrade | Update strategy + update run | `update-run.sh` | dev → acc → (approval) → prod |

### How member clusters are targeted

Fleet automatically labels every `MemberCluster` on the hub. The scenarios use
these built-in labels instead of hand-made ones, so no manual labelling is needed:

| Label | Example value | Source |
|-------|---------------|--------|
| `fleet.azure.com/group` | `dev`, `acc`, `prod` | The `group` of the Terraform fleet member (the update group) |
| `topology.kubernetes.io/region` | `swedencentral`, `northeurope` | Cluster region |
| `fleet.azure.com/cluster-name` | `aks-prod-1-demo` | AKS cluster name |
| `fleet.azure.com/resource-group` | `rg-aks-fleet-demo` | Cluster resource group |

```bash
kubectl get memberclusters --show-labels
```

> **Note:** Fleet reserves namespaces starting with `fleet-` and `kube-` on the hub.
> That's why the sample app lives in the `demo-app` namespace.

### Scenario 1: Deploy Once, Run Everywhere (PickAll)

**Story:** A platform team owns a shared application that must run on every
cluster in every environment. Instead of running `kubectl apply` against six
contexts, they define it once on the hub.

**How it works:**
1. The `demo-app` namespace, the `nginx-demo` Deployment (3 replicas) and a
   `LoadBalancer` Service are created on the **hub**. The hub only stores them;
   no pods run there.
2. The `demo-app-placement` CRP selects the **namespace**. Selecting a namespace
   propagates it together with every object inside it.
3. `placementType: PickAll` with no affinity targets every joined member. Fleet
   creates a `Work` object per member, and the member agent applies it.

```bash
kubectl config use-context fleet-hub
kubectl apply -f kubernetes-manifests/01-namespace.yaml
kubectl apply -f kubernetes-manifests/02-nginx-deployment.yaml
kubectl apply -f kubernetes-manifests/00-cluster-resource-placement.yaml

# SCHEDULED and AVAILABLE both become True (takes 1-3 minutes)
kubectl get clusterresourceplacement demo-app-placement
# Per-cluster status: Scheduled -> RolloutStarted -> Overridden -> WorkSynchronized -> Applied -> Available
kubectl describe clusterresourceplacement demo-app-placement

# The workload runs on every member, each with its own public IP
for ctx in aks-dev-1-demo aks-acc-1-demo aks-prod-1-demo aks-acc-2-demo aks-prod-2-demo; do
  kubectl get deploy,svc -n demo-app --context "$ctx"
done
```

**Try it:** Change `replicas` or the image tag in `02-nginx-deployment.yaml` and
re-apply it to the hub. Fleet creates a new resource snapshot and rolls the
change out to the members (rolling update, 25% of clusters at a time).

**Key learning:** The hub is the single source of truth. Placements describe
*where* resources go, not *what* they are.

### Scenario 2: Place a Workload on One Cluster (PickN)

**Story:** A Redis cache only needs one copy in production, ideally in
northeurope. If that cluster goes away, it should move somewhere else
automatically.

**How it works:** `pickn-demo-placement` uses `placementType: PickN` with
`numberOfClusters: 1` and two kinds of affinity:
- **Required:** `fleet.azure.com/group: prod` filters the candidates to
  `aks-prod-1-demo` and `aks-prod-2-demo`.
- **Preferred (weight 100):** `topology.kubernetes.io/region: northeurope`
  scores `aks-prod-2-demo` higher, so it wins.

```bash
kubectl apply -f kubernetes-manifests/03-pickn-placement.yaml

# Only aks-prod-2-demo-member is listed in the placement status
kubectl get clusterresourceplacement pickn-demo-placement \
  -o jsonpath='{.status.placementStatuses[*].clusterName}{"\n"}'

kubectl get pods -n pickn-demo --context aks-prod-2-demo   # redis-demo is running
kubectl get pods -n pickn-demo --context aks-prod-1-demo   # namespace not found
```

**Try it:** Change `numberOfClusters` to `2` and re-apply. Redis is then also
scheduled to `aks-prod-1-demo`. A value of `3` stays partially fulfilled
(`SCHEDULED=False`) because only two clusters match the required affinity.

**Key learning:** Required affinity filters clusters, preferred affinity ranks
them, and `PickN` keeps exactly N copies.

### Scenario 3: Per-Environment Settings (ResourceOverride)

**Story:** The same app needs different sizing per environment: small in dev,
large in prod. You don't want three copies of the manifest.

**How it works:** The `demo-app-override` `ResourceOverride` in the `demo-app`
namespace selects the `nginx-demo` Deployment and is bound to
`demo-app-placement`. As the placement rolls out, Fleet applies JSON patches per
member based on its `fleet.azure.com/group` label:

| Group | Clusters | Replicas |
|-------|----------|----------|
| `dev` | aks-dev-1-demo | 1 (override) |
| `acc` | aks-acc-1-demo, aks-acc-2-demo | 3 (hub value, no rule) |
| `prod` | aks-prod-1-demo, aks-prod-2-demo | 5 (override) |

A third rule with an empty `clusterSelectorTerms` matches every cluster. It adds a
`fleet-cluster` pod label using the `${MEMBER-CLUSTER-NAME}` variable, which Fleet
replaces with each member's name.

```bash
# Requires Scenario 1
kubectl apply -f kubernetes-manifests/04-resource-override.yaml

# The placement reports Overridden=True (reason OverriddenSucceeded)
kubectl describe clusterresourceplacement demo-app-placement | grep -A3 Overridden

for ctx in aks-dev-1-demo aks-acc-1-demo aks-prod-1-demo; do
  kubectl get deploy nginx-demo -n demo-app --context "$ctx" \
    -o jsonpath='{.metadata.name} on '"$ctx"': {.spec.replicas} replicas, label fleet-cluster={.spec.template.metadata.labels.fleet-cluster}{"\n"}'
done
```

The hub copy of the Deployment still says `replicas: 3`. Overrides are applied
only to what lands on the members.

**Key learning:** Keep one base manifest and express environment differences as
overrides keyed on cluster labels.

### Scenario 4: Publish a Service to the Fleet (ServiceExport)

**Story:** A backend service runs in both production clusters, and the platform
wants the fleet to know where all its endpoints live as the first step toward
multi-cluster traffic management.

**How it works:**
1. `multi-cluster-svc-placement` propagates the `multi-cluster-svc` namespace
   (an `agnhost` backend Deployment, a `ClusterIP` Service and a `ServiceExport`)
   to clusters where `fleet.azure.com/group=prod`.
2. On each member, the `ServiceExport` validates the Service and exports it. The
   hub receives one `InternalServiceExport` per exporting cluster.

```bash
kubectl apply -f kubernetes-manifests/05-multi-cluster-service.yaml

# On each prod member: IS-VALID=True, IS-CONFLICTED=False
kubectl get serviceexport -n multi-cluster-svc --context aks-prod-1-demo
kubectl get serviceexport -n multi-cluster-svc --context aks-prod-2-demo

# On the hub: one export per member cluster
kubectl get internalserviceexports -A
```

> **Limitation:** Consuming the export with a `MultiClusterService` (cross-cluster
> Layer 4 load balancing) also requires Azure CNI with VNet-routable pod IPs, and
> members on the same or peered VNets. This lab uses Azure CNI Overlay and two
> separate regional VNets, so it demonstrates the export side only. See
> [multi-cluster L4 load balancing](https://learn.microsoft.com/azure/kubernetes-fleet/l4-load-balancing).

**Key learning:** `ServiceExport` makes a service fleet-aware without changing
the Service itself. `IS-CONFLICTED` flags exports whose specs differ between
clusters.

### Scenario 5: Onboard an Existing Cluster

**Story:** `aks-dev-2-demo` is an existing cluster that was never managed by the
fleet. You onboard it and it immediately receives the fleet's workloads and
upgrade policy.

**Before:** It doesn't appear in `kubectl get memberclusters`, and
`kubectl get ns demo-app --context aks-dev-2-demo` returns `NotFound`.

#### Automatic Connection (Using Helper Script)

```bash
# Connect dev-2 cluster to the fleet (joins the "dev" update group)
./connect-cluster.sh rg-aks-fleet-demo

# Or specify cluster name explicitly
./connect-cluster.sh rg-aks-fleet-demo aks-dev-2-demo
```

The script will:
- Find the Fleet Manager in the resource group
- Detect standalone clusters not yet connected
- Create the fleet membership in the `dev` update group
- Verify the connection

#### Manual Connection (Step-by-Step)

```bash
RESOURCE_GROUP="rg-aks-fleet-demo"
FLEET_NAME=$(az fleet list --resource-group $RESOURCE_GROUP --query "[0].name" -o tsv)
CLUSTER_RESOURCE_ID=$(az aks show \
  --name aks-dev-2-demo \
  --resource-group $RESOURCE_GROUP \
  --query id -o tsv)

az fleet member create \
  --fleet-name $FLEET_NAME \
  --resource-group $RESOURCE_GROUP \
  --name aks-dev-2-demo-member \
  --member-cluster-id $CLUSTER_RESOURCE_ID \
  --update-group dev

az fleet member list --fleet-name $FLEET_NAME --resource-group $RESOURCE_GROUP --output table
```

#### What Happens Next

```bash
kubectl config use-context fleet-hub

# JOINED=True with fleet.azure.com/group=dev (a couple of minutes after creation)
kubectl get memberclusters --show-labels

# PickAll picks up the new member automatically. No re-apply is needed.
kubectl get clusterresourceplacement demo-app-placement \
  -o jsonpath='{.status.placementStatuses[*].clusterName}{"\n"}'

# The dev override applies too: 1 replica
kubectl get deploy nginx-demo -n demo-app --context aks-dev-2-demo
```

Scenario 2 and Scenario 4 don't change, because their required affinity only
matches `prod`.

**Key learning:** Placements are continuously reconciled. New members that match
a placement receive its resources and overrides, and the update group puts them
in the right stage of staged upgrades.

### Scenario 6: Staged Kubernetes Upgrade

**Story:** Upgrade the fleet from `kubernetes_version` (1.35) to
`target_kubernetes_version` (1.36) safely: dev first, then acc, then prod only
after a human approves.

See [Staged Upgrades with Update Strategies](#-staged-upgrades-with-update-strategies)
for the commands. During the run you can show:
- The dev stage upgrading while acc and prod stay on 1.35
  (`./update-run.sh monitor <run>`)
- The five-minute and fifteen-minute soak waits after the dev and acc stages
- The run pausing on the prod approval gate until `./update-run.sh approve <run> <gate-name>`
- The Scenario 1 workloads staying available, because upgrades surge nodes
  (`max_surge = 10%`) and drain them one at a time

**Key learning:** Update groups and strategies turn a fleet upgrade into a
repeatable, gated rollout instead of a per-cluster manual task.

### Reset the Scenarios

```bash
kubectl config use-context fleet-hub
kubectl delete -f kubernetes-manifests/04-resource-override.yaml --ignore-not-found
kubectl delete -f kubernetes-manifests/05-multi-cluster-service.yaml \
  -f kubernetes-manifests/03-pickn-placement.yaml \
  -f kubernetes-manifests/00-cluster-resource-placement.yaml --ignore-not-found
kubectl delete -f kubernetes-manifests/02-nginx-deployment.yaml \
  -f kubernetes-manifests/01-namespace.yaml --ignore-not-found
```

Deleting a placement removes its resources from the member clusters.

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
                topology.kubernetes.io/region: northeurope
```

### Resource Overrides

Customize resources per cluster without duplicating manifests:

```yaml
overrideRules:
  - clusterSelector:
      clusterSelectorTerms:
        - labelSelector:
            matchLabels:
              fleet.azure.com/group: prod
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
  --analytics-query "KubePodInventory | where Namespace == 'demo-app'"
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
