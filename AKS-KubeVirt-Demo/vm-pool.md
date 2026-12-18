# KubeVirt VirtualMachinePool demo

Use the existing [AKS KubeVirt environment](./README.md) to create two
CentOS Stream 9 VMs with their own persistent disks, scale the pool, and watch
it replace a deleted VM.
A `VirtualMachinePool` reconciles **guest VM replicas**, not AKS worker nodes:
the pool owns `VirtualMachine` objects, and each VM's `runStrategy: Always`
keeps a `VirtualMachineInstance` running in a `virt-launcher` pod.

The [pool manifest](./kubernetes-manifests/11-vm-pool.yml) defines:

| Field | Role |
| --- | --- |
| `spec.replicas` | Desired number of VMs; starts at two. |
| `spec.selector` | Matches the labels on the VM template so the pool can identify its VMs. |
| `spec.virtualMachineTemplate` | Defines each VM, including its labels and run strategy. |
| `spec.virtualMachineTemplate.spec.template` | Defines the running instance, including its disks and memory. Its labels also identify the launcher pods. |
| `spec.virtualMachineTemplate.spec.dataVolumeTemplates` | Creates a 20 GiB CentOS Stream 9 boot disk and a blank 10 GiB data disk for each VM. |

KubeVirt appends the VM index to each DataVolume name and updates the VM's
volume references to match. For example, `centos-pool-0` uses the DataVolumes
and PVCs `centos-pool-boot-0` and `centos-pool-data-0`; replica `1` gets its own
pair. The data disk is unformatted inside the guest. Both disks use
`ReadWriteOnce` Azure Disk storage, not shared storage for live migration.

## 1. Check the API and deploy

Use the demo cluster with KubeVirt v1.10.0, available KVM devices, outbound
access to `quay.io` for CDI imports, and room for up to three guests requesting
1 GiB each, plus launcher overhead. The pinned release serves
`pool.kubevirt.io/v1beta1` without enabling a feature gate. This exercise needs
CDI and the AKS `managed-csi` storage class. Three replicas request six Azure
disks (90 GiB total); provisioned disks incur charges. Use an OpenSSL build
that supports `passwd -6` to set the demo password and a matching `virtctl`
to log in over the serial console. There is no guest network interface, SSH
password login, or Service.

Run from the repository root. Check that the selected context is your lab
cluster and that the pool API, CDI, and storage class are available:

```bash
kubectl config current-context
kubectl explain virtualmachinepool --api-version=pool.kubevirt.io/v1beta1
kubectl wait --for=condition=Available cdi/cdi --timeout=2m
kubectl get storageclass managed-csi
```

Reserve `kubevirt-vm-pool` for this exercise; do not reuse a namespace that
contains other workloads. If you already deployed the Fedora version, back up
any data you need, then delete the old pool before applying the CentOS
manifest. **This deletes the old VMs and any disks owned by them.** Skip this
command if you did not deploy `fedora-pool`:

```bash
kubectl -n kubevirt-vm-pool delete vmpool/fedora-pool --cascade=foreground
```

If you already created `centos-pool` without the login Secret, don't assume
cloud-init will rerun on its existing boot disks. For a fresh test on those
VM names, back up anything you need first, then delete `centos-pool` the same
way and redeploy. **Deleting the pool also deletes its persistent disks.**

Create the namespace and set the demo password before applying the pool:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/10-vm-pool-namespace.yml
```

In a terminal, run the following and enter a disposable password at the
OpenSSL prompt. Every replica uses that password for user `centos`. The
command stores only a salted password hash in the namespace's cloud-init
Secret. Do not reuse a real password or commit the Secret.

```bash
(
  set -e
  password_hash=$(openssl passwd -6)
  kubectl -n kubevirt-vm-pool create secret generic centos-pool-cloud-init \
    --from-file=userdata=/dev/stdin <<EOF
#cloud-config
disable_root: true
ssh_pwauth: false
users:
  - name: centos
    groups: [wheel]
    shell: /bin/bash
    lock_passwd: false
    hashed_passwd: '${password_hash}'
EOF
)
```

Apply the pool only after the Secret is created:

```bash
kubectl apply -f AKS-KubeVirt-Demo/kubernetes-manifests/11-vm-pool.yml
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=2 \
  vmpool/centos-pool --timeout=15m
kubectl -n kubevirt-vm-pool get vmpool,dv,pvc
kubectl -n kubevirt-vm-pool get vm,vmi,pod -l app=centos-pool
```

Expect `DESIRED`, `CURRENT`, and `READY` to show `2`, with VMs
`centos-pool-0` and `centos-pool-1`, four successful DataVolumes, and four
bound PVCs. The boot image import can take several minutes. PVCs may wait for
scheduling because `managed-csi` uses `WaitForFirstConsumer`. If readiness
times out, describe the affected DataVolume and PVC and check the namespace's
events for import, disk provisioning, or scheduling errors. Pool readiness
does not check applications inside the guest.

Connect to the serial console through the Kubernetes API:

```bash
virtctl console centos-pool-0 --namespace kubevirt-vm-pool
```

Press Enter if the screen is blank. After cloud-init finishes on first boot,
log in as `centos` with the password you entered. Run `whoami` to verify the
login, then press `Ctrl+]` to disconnect. Your Kubernetes identity needs
permission to access the console subresource. Updating the Secret does not
rotate passwords on previously initialized boot disks.

## 2. Verify disks survive a guest restart

Delete only the running instance (VMI), not its owning VM. `runStrategy: Always`
starts a new instance for the same VM and reuses both PVCs. Run this command
before and after the restart to compare the instance and disk identities:

```bash
kubectl -n kubevirt-vm-pool get vmi/centos-pool-0 \
  pvc/centos-pool-boot-0 pvc/centos-pool-data-0 \
  -o 'custom-columns=KIND:.kind,NAME:.metadata.name,UID:.metadata.uid,PV:.spec.volumeName'
```

```bash
kubectl -n kubevirt-vm-pool delete vmi centos-pool-0
kubectl -n kubevirt-vm-pool wait --for=create vmi/centos-pool-0 --timeout=5m
kubectl -n kubevirt-vm-pool wait --for=condition=Ready vmi/centos-pool-0 --timeout=10m
```

The VMI UID changes, while both PVC UIDs and their bound PV names stay the
same. This verifies disk reuse without logging into the guest.

## 3. Scale out and verify replacement

```bash
kubectl -n kubevirt-vm-pool scale vmpool/centos-pool --replicas=3
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=3 \
  vmpool/centos-pool --timeout=15m
kubectl -n kubevirt-vm-pool get vmpool,vm,dv,pvc
```

Expect `centos-pool-2` and its own pair of disks. To see the pool replace a
VM, delete one **disposable VM**, not its VMI. **This deletes its disks and
data.** Compare the VM UID before and after deletion:

```bash
kubectl -n kubevirt-vm-pool get vm centos-pool-0 \
  -o custom-columns=NAME:.metadata.name,UID:.metadata.uid
kubectl -n kubevirt-vm-pool delete vm centos-pool-0 --cascade=foreground
kubectl -n kubevirt-vm-pool wait --for=create vm/centos-pool-0 --timeout=5m
kubectl -n kubevirt-vm-pool wait --for=condition=Ready vm/centos-pool-0 --timeout=15m
kubectl -n kubevirt-vm-pool get vm centos-pool-0 \
  -o custom-columns=NAME:.metadata.name,UID:.metadata.uid
kubectl -n kubevirt-vm-pool get vmpool
```

The VM name is reused, but the UID changes and the pool returns to three ready
replicas. Each VM owns its templated DataVolumes, so VM deletion removes those
volumes and their PVCs. The replacement imports a fresh boot disk and creates
a new blank data disk. It does not inherit the deleted VM's data.

## 4. Scale in and clean up

Scaling in deletes the removed VMs and their disks, not just their running
instances. Do not store anything you need to keep on these replicas.

```bash
kubectl -n kubevirt-vm-pool scale vmpool/centos-pool --replicas=1
kubectl -n kubevirt-vm-pool wait --for=jsonpath='{.status.readyReplicas}'=1 \
  vmpool/centos-pool --timeout=10m
kubectl -n kubevirt-vm-pool get vmpool,vm,vmi,dv,pvc
```

Expect one VM, one VMI and one pair of disks after garbage collection finishes.
Reapplying the pool manifest sets the desired count back to two.

The following deletes the pool, its VMs, DataVolumes and PVCs, then the
dedicated namespace and its cloud-init Secret. With the default `managed-csi`
reclaim policy (`Delete`), the backing Azure disks are also deleted. It leaves
AKS, KubeVirt and the other exercises in place:

```bash
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/11-vm-pool.yml --cascade=foreground
kubectl delete -f AKS-KubeVirt-Demo/kubernetes-manifests/10-vm-pool-namespace.yml
```

See the [upstream pool guide](https://kubevirt.io/user-guide/user_workloads/pool/)
for storage, Services, and autoscaling options.
