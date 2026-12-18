# AKS KubeVirt Demo

Set up a KubeVirt-ready AKS environment for learning to manage virtual machines with Kubernetes.

## Overview

This demo provides a reusable foundation for exploring [KubeVirt](https://kubevirt.io/).
Terraform provisions AKS, and the setup script installs KubeVirt and the
Containerized Data Importer (CDI). **No example virtual machines or application
workloads are deployed automatically.** Optional manifests let you create a
Fedora guest with either ephemeral or persistent disks after verifying the
environment.

The demo is for learning, not production. KubeVirt is not an officially supported
AKS add-on; see the [AKS engineering guidance](https://blog.aks.azure.com/2026/02/06/kubevirt-on-aks).

## What is KubeVirt?

KubeVirt adds Kubernetes APIs for virtual machines so that VMs and container
workloads can be managed through the same Kubernetes cluster. Key concepts:

| Resource or component | Purpose |
| --- | --- |
| `VirtualMachine` (VM) | Declares the desired configuration and lifecycle of a virtual machine. |
| `VirtualMachineInstance` (VMI) | Represents an individual VM instance and its runtime status. |
| `VirtualMachinePool` | Maintains a desired number of VMs from a common template. |
| `virt-operator` | Installs and manages KubeVirt components. |
| `virt-api` and `virt-controller` | Expose the KubeVirt API and reconcile VM resources. |
| `virt-handler` | Runs on nodes to manage VM instances and advertise virtualization devices. |
| `virtctl` | CLI for operations such as starting VMs and connecting to consoles. |

VMs use KVM for hardware acceleration. Because AKS nodes are themselves Azure
VMs, their VM size must support **nested virtualization**.

## Architecture

```mermaid
flowchart TB
    User[You: Azure CLI, Terraform, kubectl] -->|Provision| Azure[Azure subscription]
    User -->|Kubernetes API| AKS
    Azure --> RG[Resource group: rg-kubevirt-lab-dev]
    RG --> AKS[AKS cluster: aks-kubevirt-lab-dev]
    AKS --> NRG[Node resource group: rg-kubevirt-lab-dev-nodes]
    subgraph Nodes[Two Ubuntu D4s v5 nodes]
        KV[KubeVirt operator, API, controller and handlers]
        CDI[CDI operator and components]
        KVM[Nested virtualization / KVM devices]
        Future[Future VM workloads: none deployed]
    end
    NRG --> Nodes
    KV --> KVM
    KV -.-> Future
```

| Layer | Configuration |
| --- | --- |
| AKS | Free tier, Kubernetes 1.36, managed identity, public API endpoint |
| Nodes | Two shared system/workload Ubuntu `Standard_D4s_v5` nodes |
| Networking | Azure CNI Overlay and standard outbound load balancer |
| KubeVirt | Pinned to v1.10.0; operator and infrastructure components run on AKS nodes |
| CDI | Pinned to v1.67.0; imports VM disk images into persistent volumes |
| Workloads | No sample VMs, ingress controllers, or application workloads |

The two nodes allow multi-node exploration, but particular exercises, including
live migration with persistent disks, may need additional storage or networking.
The Free tier, public API and shared node pool are deliberate demo trade-offs,
not a production design.

## Contents

```text
AKS-KubeVirt-Demo/
├── README.md
├── deploy.sh                 # Provision AKS and install KubeVirt and CDI
├── install-kubevirt.sh       # Install and verify KubeVirt and CDI on the selected cluster
├── cleanup.sh                # Destroy the environment after confirmation
├── service-ssh.md            # Optional public LoadBalancer and key-only SSH walkthrough
├── deploy-service-ssh.sh     # Deploy the SSH exercise to the existing cluster
├── cleanup-service-ssh.sh    # Remove only the SSH exercise
├── test-service-ssh.sh       # Run local tests without a cluster
├── vm-pool.md                # Optional VirtualMachinePool walkthrough
├── kubernetes-manifests/
│   ├── 01-vm-instence.yml         # Optional Fedora VM with an ephemeral disk
│   ├── 02-vm-persistent-disks.yml # Optional Fedora VM with persistent disks
│   ├── 03-custom-instancetype-preference.yml # Namespaced and cluster-wide profiles
│   ├── 04-vm-custom-instancetype-preference.yml # VM using namespaced profiles
│   ├── 05-vm-cluster-instancetype-preference.yml # VM using cluster-wide profiles
│   ├── 06-ssh-namespace.yml       # Dedicated namespace for the SSH exercise
│   ├── 07-ssh-cloud-init-secret.yml # Cloud-init Secret with a public-key placeholder
│   ├── 08-ssh-vm.yml              # Fedora VM with key-only SSH
│   ├── 09-ssh-service.yml         # LoadBalancer template restricted by source IP
│   ├── 10-vm-pool-namespace.yml   # Dedicated namespace for the VM pool
│   └── 11-vm-pool.yml             # Two CentOS Stream 9 VMs with per-VM persistent disks
└── terraform/
    ├── main.tf               # Resource group and AKS cluster
    ├── variables.tf          # Azure region
    └── outputs.tf            # Names and subscription for deployment and cleanup
```

Existing deployments retain their `*-lab-*` Azure resource names. Renaming this
folder does **not** rename or recreate the cluster.

## Prerequisites

| Tool | Purpose |
| --- | --- |
| [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) | Authenticate and manage AKS |
| [Terraform](https://developer.hashicorp.com/terraform/install) 1.5+ | Provision and destroy infrastructure |
| [kubectl](https://kubernetes.io/docs/tasks/tools/) 1.35-1.37 | Manage the Kubernetes 1.36 cluster |
| [jq](https://jqlang.org/) | Check KVM device availability |
| [virtctl](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/) | Manage virtual machines; use a version matching KubeVirt |

Sign in with `az login` and select a subscription with `az account set`. You
need permission to create AKS and its associated resources. The Azure resource
providers must already be registered; Terraform does not register them.

The default region is Sweden Central. The subscription needs available
`Standard_D4s_v5` capacity and at least eight available regional and DSv5-family
vCPUs. AKS upgrades may temporarily need four additional vCPUs for a surge node.
To choose another region, set `TF_VAR_location` and first verify that the VM size
and Kubernetes version are available there.

## Quick start

Run these commands from the repository root. **Skip deployment if you already
have the environment and local Terraform state**; continue with
[Connect and verify](#connect-and-verify).

```bash
az login
az account show --output table
bash AKS-KubeVirt-Demo/deploy.sh
```

The script uses the active Azure CLI subscription and offers an interactive
sign-in if none is active. It refuses to use existing local state belonging to a
different subscription. It generates and applies a Terraform plan, merges AKS
credentials into your kubeconfig, selects the demo context, and installs KubeVirt
and CDI. Review the configuration and estimated cost before running it:
**the generated plan is applied without a second prompt**.

The Azure CLI writes to `~/.kube/config`, or the first path in `KUBECONFIG` when
set. The deployment script overwrites conflicting AKS entries without prompting.
The selected context remains available for subsequent kubectl commands.

Terraform state is stored in `terraform/` and can contain sensitive credentials.
Keep the state and backup secure and do not commit them. The same state is needed
to manage and clean up this deployment.

## Connect and verify

The deployment script selects the demo context. To reconnect later if necessary:

```bash
az aks get-credentials --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
kubectl config current-context
kubectl get nodes
```

Both nodes should be `Ready`. Check KubeVirt and its components:

```bash
kubectl -n kubevirt get kubevirt
kubectl -n kubevirt wait kubevirt kubevirt --for=condition=Available --timeout=120s
kubectl -n kubevirt get pods -o wide
```

The KubeVirt resource should be available, with operator, API, controller and
handler pods running. Each node should advertise a KVM device:

```bash
kubectl get nodes -o json | jq -r '.items[] | [.metadata.name, (.status.allocatable["devices.kubevirt.io/kvm"] // "not advertised")] | @tsv'
```

Kubernetes can display device quantities as `1k`; a positive value indicates an
advertised device. Check that CDI is available for importing persistent VM
disks:

```bash
kubectl get cdi cdi
kubectl wait --for=condition=Available cdi/cdi --timeout=10m
kubectl -n cdi get pods
```

The setup checks device availability but does not boot a test VM. Confirm there
are no VM resources until you create your own:

```bash
kubectl get virtualmachines,virtualmachineinstances -A
```

## Deploy the first VM

The included [Fedora VM manifest](./kubernetes-manifests/01-vm-instence.yml)
creates a small guest in the `default` namespace. It uses an ephemeral
container disk, so changes inside the VM are lost if it is recreated. The VM
starts automatically after it is created.

The cloud-init configuration contains a public demo password. Change it before
applying the manifest if needed; use only a throwaway password, never a real
or reused one. The password is stored in plain text:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/01-vm-instence.yml
kubectl get vm,vmi --namespace default
kubectl wait --for=condition=Ready vm/vmi-fedora \
  --namespace default --timeout=5m
```

Connect to the guest with SSH. `virtctl` tunnels the connection through the
Kubernetes API, so this example does not require exposing SSH with a public IP
or Kubernetes Service. Enter the password configured above when prompted:

```bash
virtctl ssh fedora@vm/vmi-fedora/default
```

For serial console access, use the same `fedora` account and password at the
guest login prompt:

```bash
virtctl console vmi-fedora --namespace default
```

Press `Ctrl+]` to disconnect from the serial console. Your Kubernetes identity
must have permission to access the relevant KubeVirt console and port-forward
subresources.

For external SSH through a Kubernetes Service with public-key-only
authentication, follow the [Service and SSH exercise](./service-ssh.md).
It reuses this cluster and restricts its public LoadBalancer to your supplied
public IPv4 `/32`.

## Deploy a VM with persistent disks

The separate [persistent VM manifest](./kubernetes-manifests/02-vm-persistent-disks.yml)
creates a Fedora VM with a 20 GiB boot disk and a blank 10 GiB data disk.
The Containerized Data Importer (CDI) imports the same Fedora container disk as
the first exercise into a boot DataVolume and its PVC. A separate PVC backs the
data disk. The AKS `managed-csi` storage class dynamically provisions Azure
Disk PVs; check `kubectl get storageclass managed-csi` first, or change the
storage class in both resources if needed.

The deployment calls `install-kubevirt.sh` to install KubeVirt and CDI. To run
the installer separately against the currently selected cluster, first check
the context and then run:

```bash
kubectl config current-context
bash AKS-KubeVirt-Demo/install-kubevirt.sh
```

The installer reapplies the pinned KubeVirt configuration as well as installing
CDI. If you only need CDI on an existing cluster, use the commands below instead.
See the [upstream installation guide](https://kubevirt.io/user-guide/storage/containerized_data_importer/):

```bash
kubectl apply --server-side -f https://github.com/kubevirt/containerized-data-importer/releases/download/v1.67.0/cdi-operator.yaml
kubectl wait --for=condition=Established crd/cdis.cdi.kubevirt.io --timeout=5m
kubectl rollout status deployment/cdi-operator --namespace cdi --timeout=5m
kubectl apply -f https://github.com/kubevirt/containerized-data-importer/releases/download/v1.67.0/cdi-cr.yaml
kubectl wait --for=condition=Available cdi/cdi --timeout=10m
kubectl wait --for=condition=Established crd/datavolumes.cdi.kubevirt.io --timeout=5m
```

The manifest contains a public demo password in plain text. Change it if needed;
use only a throwaway password, never a real or reused one. Then:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/02-vm-persistent-disks.yml
kubectl get datavolume,pvc,vm,vmi --namespace default
kubectl wait --for=condition=Ready vm/vmi-fedora-persistent \
  --namespace default --timeout=15m
virtctl ssh fedora@vm/vmi-fedora-persistent/default
```

The import and Azure Disk provisioning can take several minutes. With a
`WaitForFirstConsumer` storage class, claims can remain pending until the VM
is scheduled. If import or startup fails, inspect the DataVolume, PVCs and
events with `kubectl describe`.

Inside the guest, use `lsblk -f` to identify the blank data disk. It must be
partitioned or formatted and mounted before use; verify the device carefully
before formatting so that you do not erase the boot disk. Configure a persistent
mount in the guest if needed. Both disks preserve changes across VM restarts
and recreation as long as their PVCs remain. The `ReadWriteOnce` Azure disks
are not suitable for shared-storage live migration and incur storage charges.

### Check that disk data persists

This exercise writes one marker to the boot disk and another to the data disk,
then checks them after KubeVirt replaces the running VM instance. First check
the DataVolume and claims from your workstation:

```bash
kubectl get datavolume fedora-persistent-boot -n default
kubectl get pvc fedora-persistent-boot fedora-persistent-data -n default -o wide
kubectl get vmi vmi-fedora-persistent -n default \
  -o jsonpath='{.metadata.uid}'; echo
virtctl ssh fedora@vm/vmi-fedora-persistent/default
```

Note the instance UID for comparison after the restart. In the guest, inspect
the disks and confirm which one is the boot disk:

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
findmnt -T /
```

The second disk should be blank and approximately 10 GiB. If it is missing, do
not continue: check the VM's disk configuration, PVC status and VMI events.
This disk is not automatically formatted or mounted.

**Formatting erases a disk.** The following example is only for a newly created,
empty data disk confirmed to be `/dev/vdb`. If the device name differs, replace
it in both commands; never format the boot disk or a disk containing data.

```bash
sudo mkfs.ext4 /dev/vdb
sudo mkdir -p /mnt/kubevirt-data
sudo mount /dev/vdb /mnt/kubevirt-data
findmnt -T /mnt/kubevirt-data
```

Confirm `findmnt` shows the data disk, not the root filesystem. Write the
markers and exit the guest:

```bash
printf 'persistent boot disk\n' > ~/pv-boot-check.txt
printf 'persistent data disk\n' | sudo tee /mnt/kubevirt-data/pv-data-check.txt
sync
exit
```

From your workstation, restart the VM and watch until a **new UID** appears.
This can take several minutes:

```bash
virtctl restart vmi-fedora-persistent --namespace default
kubectl get vmi vmi-fedora-persistent -n default -w \
  -o custom-columns=NAME:.metadata.name,UID:.metadata.uid,PHASE:.status.phase
```

Press `Ctrl+C` after confirming the UID has changed. If the watch started
after the replacement, compare the UID using the earlier `jsonpath` command.
If the instance is temporarily absent, retry the watch. Then wait for readiness
and reconnect:

```bash
kubectl wait --for=condition=Ready vmi/vmi-fedora-persistent -n default --timeout=10m
virtctl ssh fedora@vm/vmi-fedora-persistent/default
```

The data disk was mounted manually, so mount it again after checking its device
name with `lsblk -f`. Substitute the correct data device if it is not `/dev/vdb`:

```bash
lsblk -f
sudo mount /dev/vdb /mnt/kubevirt-data
findmnt -T /mnt/kubevirt-data
cat ~/pv-boot-check.txt
cat /mnt/kubevirt-data/pv-data-check.txt
```

The expected output is `persistent boot disk` and `persistent data disk`.
The guest's boot disk can show several mount points on one device; use
`findmnt` to inspect them. For automatic mounting, configure the data disk by
filesystem UUID in the guest. The example does not modify `/etc/fstab`.

The DataVolume and data PVC are independent of the VM, so deleting just the VM
does not delete them. To remove the VM and **permanently delete both disks and
their data**, run:

```bash
kubectl delete vm vmi-fedora-persistent --namespace default
kubectl delete datavolume fedora-persistent-boot --namespace default
kubectl delete pvc fedora-persistent-data --namespace default
```

The dynamically provisioned PVs normally follow the storage class's reclaim
policy; check it if you need to confirm whether the Azure disks are deleted.

## Explore custom instance types and preferences

An **instance type** supplies required resources such as guest CPU and memory.
Values from an instance type cannot be overridden in the VM: specifying
conflicting CPU or memory in the VM is rejected. A **preference** supplies
defaults, such as disk bus and CPU topology, which the VM can override.
These are different from a VMI: a VMI is the running instance of a VM.

The [profile manifest](./kubernetes-manifests/03-custom-instancetype-preference.yml)
defines both scopes:

| Scope | Instance type | Preference | Available to |
| --- | --- | --- | --- |
| Namespace | `VirtualMachineInstancetype/lab-small` | `VirtualMachinePreference/lab-fedora` | VMs in `default` |
| Cluster | `VirtualMachineClusterInstancetype/kubevirt-lab-small` | `VirtualMachineClusterPreference/kubevirt-lab-fedora` | VMs in any namespace |

Both instance types provide two vCPUs and 1 GiB of guest memory. Both
preferences select VirtIO disks and a VirtIO network interface, but the
namespaced preference selects CPU cores while the cluster preference selects
CPU sockets. The profiles are custom resources; they are not the built-in
common instance types. A VM references them by kind and name. Omitting the
matcher kind defaults to the cluster-wide kind, not the namespaced kind.

The [namespaced-profile VM](./kubernetes-manifests/04-vm-custom-instancetype-preference.yml)
overrides the boot disk bus to SATA, while the
[cluster-profile VM](./kubernetes-manifests/05-vm-cluster-instancetype-preference.yml)
uses the preferred VirtIO bus for both disks. Both VMs run in `default`;
the cluster profiles could also be used from another namespace, subject to
Kubernetes permissions.

### Create the profiles and VMs

With the cluster and KubeVirt available, apply the profiles before the VMs.
Creating the cluster-wide resources requires cluster-scoped permissions.
Check for resources with the same names first; `kubectl apply` modifies existing
objects. Run from the repository root:

```bash
kubectl config current-context
kubectl get virtualmachineinstancetype lab-small -n default
kubectl get virtualmachinepreference lab-fedora -n default
kubectl get virtualmachineclusterinstancetype kubevirt-lab-small
kubectl get virtualmachineclusterpreference kubevirt-lab-fedora
kubectl get vm fedora-custom-profile -n default
kubectl get vm fedora-cluster-profile -n default
```

`NotFound` means a name is available. If an object already exists, do not
overwrite it: choose another name and update its references in the VM manifest.
Resolve permission or connectivity errors before continuing.

Both VM manifests use the same public demo password as the earlier Fedora
examples. Cloud-init stores it in plain text in the VM resource. Change it in
both manifests before applying if needed, and use only a throwaway password,
never a real or reused one. Then apply:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/03-custom-instancetype-preference.yml
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/04-vm-custom-instancetype-preference.yml
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/05-vm-cluster-instancetype-preference.yml
kubectl get virtualmachineinstancetype lab-small -n default -o yaml
kubectl get virtualmachinepreference lab-fedora -n default -o yaml
kubectl get virtualmachineclusterinstancetype kubevirt-lab-small -o yaml
kubectl get virtualmachineclusterpreference kubevirt-lab-fedora -o yaml
kubectl get vm fedora-custom-profile fedora-cluster-profile -n default
```

### Compare the VMs

Both VMs start automatically after they are created. Wait for the resulting VMIs:

```bash
kubectl wait --for=create vmi/fedora-custom-profile -n default --timeout=2m
kubectl wait --for=condition=Ready vmi/fedora-custom-profile -n default --timeout=10m
kubectl wait --for=create vmi/fedora-cluster-profile -n default --timeout=2m
kubectl wait --for=condition=Ready vmi/fedora-cluster-profile -n default --timeout=10m
```

```bash
for vm in fedora-custom-profile fedora-cluster-profile; do
  kubectl get vmi "$vm" -n default -o json | jq '{
    name: .metadata.name,
    cpu: .spec.domain.cpu,
    memory: .spec.domain.memory,
    disks: .spec.domain.devices.disks,
    interfaces: .spec.domain.devices.interfaces
  }'
done
```

Expect `1Gi` guest memory for both. The namespaced-profile VM has two cores,
a `sata` container disk override and a `virtio` cloud-init disk. The
cluster-profile VM has two sockets and both disks use `virtio`. Both interface
models are `virtio`. The VMs use ephemeral container disks; no CDI or persistent
disks are needed. If a VMI does not become ready, inspect it with
`kubectl describe vmi <name> -n default` and check its events.

Connect as `fedora` using the password in the corresponding manifest:

```bash
virtctl ssh fedora@vm/fedora-custom-profile/default
virtctl ssh fedora@vm/fedora-cluster-profile/default
```

Alternatively, run `virtctl console <name> -n default` and log in at the serial
console. Press `Ctrl+]` to disconnect.

To experiment with different values, edit the profile manifest and reapply it.
Reapplying the file updates all four profiles, including the cluster-wide
resources, so coordinate any shared changes with other users.
KubeVirt captures profile revisions for a VM, so a running VM does not
automatically pick up profile changes. Delete and recreate this disposable VM
after updating its namespaced profile, then inspect the new VMI
again. The same procedure works with the cluster-profile VM's manifest:

```bash
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/04-vm-custom-instancetype-preference.yml
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/03-custom-instancetype-preference.yml
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/04-vm-custom-instancetype-preference.yml
kubectl wait --for=create vmi/fedora-custom-profile -n default --timeout=2m
kubectl wait --for=condition=Ready vmi/fedora-custom-profile -n default --timeout=10m
```

### Clean up the exercise

The profile manifest also deletes the cluster-wide resources, which may be
used by VMs in other namespaces. Before removing them, confirm that no other
VMs use them and that they are the resources you created for this exercise.
Deleting a profile does not delete VMs in other namespaces.

```bash
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/04-vm-custom-instancetype-preference.yml
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/05-vm-cluster-instancetype-preference.yml
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/03-custom-instancetype-preference.yml
```

For more detail, see the [KubeVirt instance types and preferences guide](https://kubevirt.io/user-guide/user_workloads/instancetypes/).

## Learning path

1. **Explore the APIs:** inspect `kubectl get crd | grep kubevirt.io` and compare
   the VM and VMI concepts in the [KubeVirt user guide](https://kubevirt.io/user-guide/).
2. **Inspect the control plane:** view the KubeVirt pods and the handler on each
   node. Learn how the operator reconciles the KubeVirt custom resource.
3. **Create your first VM:** follow [Deploy the first VM](#deploy-the-first-vm)
   or the upstream [virtual machine guide](https://kubevirt.io/user-guide/user_workloads/creating_vms/).
4. **Reuse VM configurations:** try [custom instance types and preferences](#explore-custom-instance-types-and-preferences).
5. **Scale guest VMs:** follow the [VirtualMachinePool exercise](./vm-pool.md)
   to scale replicas, inspect their persistent disks, and replace a deleted VM.
6. **Explore storage, networking and migration:** review the relevant KubeVirt
   documentation and their prerequisites before creating resources. Additional
   disks, services or public IPs can incur charges.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Azure login or wrong subscription | Run `az account show`; use `az login` and `az account set` if needed. |
| SKU or quota error | Check D4s v5 availability and regional/DSv5 vCPU quota in the selected region. |
| KubeVirt not available | Run `kubectl -n kubevirt get pods -o wide` and `kubectl -n kubevirt describe kubevirt kubevirt`. |
| DataVolume kind not found or CDI not available | Install CDI as described in [Deploy a VM with persistent disks](#deploy-a-vm-with-persistent-disks), then check `kubectl -n cdi get pods`. |
| KVM not advertised | Confirm both nodes use a nested-virtualization-capable SKU and inspect `virt-handler` pods. |
| Cannot connect with kubectl | Check the active subscription and context, then fetch credentials again. Use a compatible kubectl version. |
| Terraform state missing | Restore the original state before modifying or destroying the cluster; do not start a new deployment against existing resource names. |

## Costs and stopping

As of 2026-12-07, public Linux pay-as-you-go pricing for two D4s v5 nodes in
Sweden Central is approximately EUR 271.56 for 730 hours of compute. Disks,
networking, taxes, surge nodes and later exercises cost extra. Prices and
subscription discounts vary; this estimate is not a budget limit.

```bash
az aks stop --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
az aks start --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
```

Stopping reduces compute charges, but retained disks, networking and other
resources may still incur charges.

## Cleanup

Cleanup deletes the cluster and all its workloads and data. Select the
subscription used for deployment, then confirm the cleanup prompt:

```bash
az account show --output table
bash AKS-KubeVirt-Demo/cleanup.sh
```

The script requires the original local Terraform state and refuses a different
subscription. After you confirm, Terraform destroys the resources with
`-auto-approve` without a separate plan-review prompt. The script then verifies
both resource groups are gone, removes
the default lab kubeconfig context, and then removes local state and the provider
cache. Before destroying resources, the script saves deployment identifiers in
`terraform/terraform.tfstate.cleanup.json` so verification and local cleanup can
be retried even after Terraform removes its outputs. Keep this file and the state
secure; they are removed after successful cleanup. Custom-named contexts
and kubeconfig cluster and user entries are not removed. The script does not
attempt to remove resources outside the lab resource groups.
