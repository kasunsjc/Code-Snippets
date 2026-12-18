# KubeVirt VirtualMachinePool demo

Use the existing [AKS KubeVirt environment](./README.md) to create two
identical Fedora VMs, scale the pool, and watch it replace a deleted VM.
A `VirtualMachinePool` reconciles **guest VM replicas**, not AKS worker nodes:
the pool owns `VirtualMachine` objects, and each VM's `runStrategy: Always`
keeps a `VirtualMachineInstance` running in a `virt-launcher` pod.

The [pool manifest](./kubernetes-manifests/11-vm-pool.yml) has two templates:

| Field | Role |
| --- | --- |
| `spec.replicas` | Desired number of VMs; starts at two. |
| `spec.selector` | Matches the labels on the VM template so the pool can identify its VMs. |
| `spec.virtualMachineTemplate` | Defines each VM, including its labels and run strategy. |
| `spec.virtualMachineTemplate.spec.template` | Defines the running instance, including its disk and memory. Its labels also identify the launcher pods. |

## 1. Check the API and deploy

Use the demo cluster with KubeVirt v1.10.0, available KVM devices, outbound
access to `quay.io`, and room for up to three guests requesting 1 GiB each,
plus launcher overhead. The pinned release serves `pool.kubevirt.io/v1beta1`
without enabling a feature gate. These guests have ephemeral disks and no
guest network interface, SSH credentials, Service, or persistent volumes.
CDI is not required for this exercise.

Run from the repository root. Check that the selected context is your lab
cluster and that `kubectl explain` finds the beta API before continuing:

```bash
kubectl config current-context
kubectl explain virtualmachinepool --api-version=pool.kubevirt.io/v1beta1
```

Reserve `kubevirt-vm-pool` for this exercise; do not reuse a namespace that
contains other workloads. Apply only these two files:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/10-vm-pool-namespace.yml
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/11-vm-pool.yml
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=2 \
  vmpool/fedora-pool --timeout=10m
kubectl -n kubevirt-vm-pool get vmpool
kubectl -n kubevirt-vm-pool get vm,vmi,pod -l app=fedora-pool
```

Expect `DESIRED`, `CURRENT`, and `READY` to show `2`, with VMs
`fedora-pool-0` and `fedora-pool-1`. Pool readiness counts ready VMs; it
doesn't check that any particular application in the guest is running. If
readiness times out, inspect `kubectl -n kubevirt-vm-pool describe vmpool
fedora-pool` and `kubectl -n kubevirt-vm-pool get events --sort-by=.lastTimestamp`
for image-pull, scheduling, or VM startup errors.

## 2. Scale out and verify replacement

```bash
kubectl -n kubevirt-vm-pool scale vmpool/fedora-pool --replicas=3
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=3 \
  vmpool/fedora-pool --timeout=10m
kubectl -n kubevirt-vm-pool get vmpool,vm
```

Expect a third VM, `fedora-pool-2`. Now delete one **demo VM**, not just its
VMI: deleting only the VMI would demonstrate the VM's `Always` run strategy
rather than the pool controller replacing a VM. Compare the VM UID before and
after deletion:

```bash
kubectl -n kubevirt-vm-pool get vm fedora-pool-0 \
  -o custom-columns=NAME:.metadata.name,UID:.metadata.uid
kubectl -n kubevirt-vm-pool delete vm fedora-pool-0
kubectl -n kubevirt-vm-pool wait --for=create vm/fedora-pool-0 --timeout=2m
kubectl -n kubevirt-vm-pool wait --for=condition=Ready vm/fedora-pool-0 --timeout=10m
kubectl -n kubevirt-vm-pool get vm fedora-pool-0 \
  -o custom-columns=NAME:.metadata.name,UID:.metadata.uid
kubectl -n kubevirt-vm-pool get vmpool
```

The VM name is reused, but the UID changes and the pool returns to three ready
replicas. The replacement boots from the image; changes on the deleted VM's
disk do not carry over.

## 3. Scale in and clean up

```bash
kubectl -n kubevirt-vm-pool scale vmpool/fedora-pool --replicas=1
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=1 \
  vmpool/fedora-pool --timeout=10m
kubectl -n kubevirt-vm-pool get vmpool,vm,vmi
```

Expect one VM and one VMI after scale-in completes. Reapplying the original
pool manifest sets the desired count back to two.

The following deletes the pool, its VMs and their ephemeral data, then the
dedicated namespace. It leaves AKS, KubeVirt and the other exercises in place:

```bash
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/11-vm-pool.yml --cascade=foreground
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/10-vm-pool-namespace.yml
```

See the [upstream pool guide](https://kubevirt.io/user-guide/user_workloads/pool/)
for storage, Services, and autoscaling options.
