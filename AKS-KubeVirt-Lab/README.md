# AKS KubeVirt Lab

Provision a KubeVirt-ready AKS environment without deploying example virtual machines.

## What this creates

- An AKS Free-tier cluster in Sweden Central with two Ubuntu `Standard_D4s_v5` nodes, Azure CNI Overlay, and an explicitly named node resource group.
- KubeVirt v1.10.0, installed on AKS worker nodes with hardware virtualization enabled.
- No example VMs, ingress controllers, or demo workloads.

The two-node lab is designed for learning, not high availability. Some labs, including live migration with persistent disks, may need additional storage or networking configuration. The Kubernetes API endpoint is public. KubeVirt is not an officially supported AKS add-on; see the [AKS engineering guidance](https://blog.aks.azure.com/2026/02/06/kubevirt-on-aks).

## Prerequisites

Install Azure CLI, Terraform, kubectl 1.35-1.37, jq and optionally [virtctl](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/). Sign in with `az login`, select the intended subscription using `az account set`, and ensure it has permissions to create AKS and its associated resources. No subscription ID is stored in the configuration.

The required Azure resource providers must already be registered; Terraform does not register providers automatically.

The selected region must have available `Standard_D4s_v5` capacity and at least eight available regional and DSv5-family vCPUs. AKS upgrades may temporarily need an additional four vCPUs for the surge node. Change the region with `TF_VAR_location` only after checking SKU and Kubernetes version availability.

## Deploy

```bash
az account show --output table
bash AKS-KubeVirt-Lab/deploy.sh
```

The script uses the active Azure CLI subscription, offers an interactive sign-in if none is active, and refuses to reuse existing local state with a different subscription. In non-interactive sessions it exits with sign-in instructions. It installs KubeVirt using a temporary kubeconfig rather than changing your current kubectl context. Terraform state is local and can contain sensitive data; do not commit it.

To access the cluster afterward:

```bash
az aks get-credentials --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
kubectl get nodes
kubectl get pods -n kubevirt
kubectl get vms -A
```

The VM list should be empty until you create your own labs. The installer checks that every node advertises a KVM device; it does not boot a test VM.

## Costs and stopping

As of 2026-12-07, public Linux pay-as-you-go pricing for two D4s v5 nodes in Sweden Central is approximately EUR 271.56 for 730 hours of compute. Disks, networking, taxes, surge nodes and any later lab resources are additional; rates and subscription discounts vary. This estimate is not a budget limit.

```bash
az aks stop --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
az aks start --resource-group rg-kubevirt-lab-dev --name aks-kubevirt-lab-dev
```

Stopping reduces compute charges, but retained disks, networking and other resources may still incur charges.

## Cleanup

This deletes the cluster and all lab workloads and their data. Select the subscription used for deployment, then review and confirm the Terraform destroy plan:

```bash
az account show --output table
bash AKS-KubeVirt-Lab/cleanup.sh
```

The script requires the original local Terraform state and refuses to run against a different subscription. After a successful destroy, it verifies that both resource groups are gone, removes the default lab kubeconfig context, and then removes the local state and provider cache. If destroy, verification, or context removal fails, it retains the state for investigation. Custom-named contexts and kubeconfig cluster and user entries are not removed. The script does not attempt to remove resources outside the lab resource groups.
