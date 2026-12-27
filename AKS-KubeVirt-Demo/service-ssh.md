# AKS KubeVirt Service and SSH Demo

Expose a KubeVirt VM through an IP-restricted LoadBalancer Service and connect using SSH keys.

## What this demonstrates

Reuse an existing AKS cluster with KubeVirt, boot a Fedora VM, and reach it from
your workstation using standard OpenSSH without a Kubernetes API tunnel.
This optional exercise reuses the cluster from the [main walkthrough](./README.md).
It does not provision a cluster or install cluster-wide components. KubeVirt is not
an officially supported AKS add-on; this is a disposable learning demo, not a
production design.

```mermaid
flowchart LR
    Client[Workstation: private SSH key] -->|TCP 22, allowed public IPv4 /32| LB[Azure public LoadBalancer]
    LB --> Service[Service: fedora-ssh]
    Service -->|selector app=fedora-ssh| Pod[virt-launcher pod]
    Pod -->|masquerade, TCP 22| VM[Fedora guest: public key]
```

The Service selects labels on the **VM's instance template**, not just the VM
object. KubeVirt propagates those labels to the VMI and launcher pod.
The guest's masquerade interface forwards port 22 from the pod to the VM.
`externalTrafficPolicy: Local` preserves the client source IP; Azure probes
send traffic only to nodes with local ready endpoints.

## Prerequisites

- An existing AKS Standard Load Balancer cluster with working KubeVirt, KVM
  capacity, and about 1 GiB of spare memory for the guest.
- `kubectl` compatible with your cluster, `jq`, OpenSSH (`ssh`, `ssh-keygen`),
  and Bash. Install matching `virtctl` for the verification steps.
- Permission to create a namespace, Secret, VM and Service, plus KubeVirt
  port-forward access for trusted initial host verification.
- Outbound image access to `quay.io`; Azure policy/quota must allow a public IP
  and load-balancer rules. These Azure resources incur charges.
- Your workstation's current **public egress IPv4**. Obtain it from your network
  administrator or a trusted IP lookup. Behind a VPN/NAT, use its egress IP,
  not your laptop's private address.

Check the selected cluster before deploying:

```bash
kubectl config current-context
kubectl get nodes
kubectl -n kubevirt get kubevirt
```

The scripts use the current context without switching it. The fixed namespace
`kubevirt-service-ssh` is reserved for this demo; do not put unrelated resources
there. The example uses an ephemeral container disk pinned to the same Fedora
image as the foundation demo. Guest data and host keys disappear when its VMI
is recreated. CDI and persistent volumes are not required.

## 1. Generate a dedicated SSH key

Run from the repository root:

```bash
ssh-keygen -t ed25519 -a 100 -f "$HOME/.ssh/kubevirt-service-demo" -C kubevirt-service-demo
```

Choose a strong passphrase at the prompt. Do not overwrite an existing key.
Keep the private key on your workstation; only the `.pub` file is submitted to
Kubernetes. Never put private keys in manifests, Secrets, source control or the VM.
Optionally use your local SSH agent to avoid repeated passphrase prompts:

```bash
ssh-add "$HOME/.ssh/kubevirt-service-demo"
```

## 2. Deploy the VM and restricted Service

Replace the placeholder below with your actual public IPv4:

```bash
bash AKS-KubeVirt-Demo/deploy-service-ssh.sh \
  "$HOME/.ssh/kubevirt-service-demo.pub" YOUR_PUBLIC_IPV4/32
```

The script validates a single Ed25519 public key and an IPv4 `/32` before any
cluster changes. It then applies the manifests in order:

| Manifest | Purpose |
| --- | --- |
| [06-ssh-namespace.yml](./kubernetes-manifests/06-ssh-namespace.yml) | Dedicated namespace for the exercise |
| [07-ssh-cloud-init-secret.yml](./kubernetes-manifests/07-ssh-cloud-init-secret.yml) | Cloud-init userdata: creates `fedora` with your public key and key-only SSH |
| [08-ssh-vm.yml](./kubernetes-manifests/08-ssh-vm.yml) | Fedora VM that reads the Secret on first boot |
| [09-ssh-service.yml](./kubernetes-manifests/09-ssh-service.yml) | LoadBalancer for TCP 22, restricted to your `/32` |

The Secret manifest contains a `__SSH_PUBLIC_KEY__` placeholder; the script
replaces it with your validated public key. The equivalent manual step is:

```bash
sed "s|__SSH_PUBLIC_KEY__|$(cat "$HOME/.ssh/kubevirt-service-demo.pub")|" \
  AKS-KubeVirt-Demo/kubernetes-manifests/07-ssh-cloud-init-secret.yml |
  kubectl apply -f -
```

Only the public key goes into the Secret. The script also sets your explicit
`loadBalancerSourceRanges` on the Service.
It does not discover your IP through an external website. The checked-in Service
uses an RFC 5737 documentation address, not `0.0.0.0/0`; use the deployment script
rather than applying the whole manifests directory.

Inspect the resources:

```bash
kubectl -n kubevirt-service-ssh get vm,vmi,pods,svc
kubectl -n kubevirt-service-ssh get endpointslices \
  -l kubernetes.io/service-name=fedora-ssh
kubectl -n kubevirt-service-ssh get service fedora-ssh \
  -o jsonpath='{.spec.loadBalancerSourceRanges}{"\n"}'
```

The Service gets its own public frontend IP. AKS nodes do not need public IPs.
Do not manually change AKS-managed NSGs or load-balancer rules. The source range
restricts external access through this Service, **not all in-cluster access**.

## 3. Verify cloud-init and the SSH host key through the Kubernetes API

VM `Ready` means the VM is running, not that guest initialization succeeded.
In a separate terminal, open a loopback-only tunnel over your authenticated
Kubernetes connection:

```bash
virtctl -n kubevirt-service-ssh port-forward vm/fedora-ssh 2222:22
```

Connect through that trusted API path and wait for cloud-init:

```bash
ssh -p 2222 -i "$HOME/.ssh/kubevirt-service-demo" \
  -o IdentitiesOnly=yes -o HostKeyAlgorithms=ssh-ed25519 \
  fedora@127.0.0.1 \
  'sudo cloud-init status --wait && sudo sshd -T | grep -E "^(authenticationmethods|passwordauthentication|kbdinteractiveauthentication|permitrootlogin) " && sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'
```

The first SSH prompt here is trust-on-first-use over the Kubernetes API tunnel;
it assumes your kubeconfig, API server and cluster are trusted. Record the
Ed25519 SHA256 host fingerprint. Confirm cloud-init reports success,
`authenticationmethods publickey`, password and keyboard-interactive
authentication `no`, and root login `no`. Do not continue if these checks fail.
Retry if SSH is not listening yet. Stop the tunnel with Ctrl+C when finished.

## 4. SSH through the external Service

```bash
EXTERNAL_IP=$(kubectl -n kubevirt-service-ssh get service fedora-ssh \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
ssh -i "$HOME/.ssh/kubevirt-service-demo" \
  -o IdentitiesOnly=yes -o HostKeyAlgorithms=ssh-ed25519 "fedora@$EXTERNAL_IP"
```

Use the **private key file** created in step 1 with `-i`; do not pass its
`.pub` file. A plain `ssh fedora@$EXTERNAL_IP` may fail with
`Permission denied (publickey)` because SSH does not automatically try this
demo-specific filename. `IdentitiesOnly=yes` makes SSH offer that key rather
than trying other keys loaded in your agent. If you chose a different key name,
replace the path with that private key. The matching public key must be the one
provided to `deploy-service-ssh.sh` when this VM first booted.

Compare the first-connection host fingerprint with the one obtained through the
trusted tunnel **before accepting it**. Never use `StrictHostKeyChecking=no` or
discard known-hosts checks. The public connection no longer uses `virtctl`.
Inside the guest, run `hostnamectl` and `ip address` to identify the VM.

Security layers in this demo:

| Layer | Configuration |
| --- | --- |
| Network | One allowed public IPv4 `/32`; only TCP 22 is exposed |
| Authentication | Ed25519 public key; locked account password; no SSH password or keyboard-interactive login |
| Root | Direct root SSH disabled; use the `fedora` account |
| SSH forwarding | Agent, TCP and X11 forwarding disabled |
| Host identity | Verify the fingerprint through the Kubernetes API before external access |

The `fedora` user has passwordless sudo for this learning exercise: anyone with
its private key has administrator access. Production systems should use approved
images, restricted privileges, private connectivity (VPN/internal LoadBalancer),
appropriate network policies and RBAC, short-lived SSH certificates, auditing,
and protected persistent disks. Kubernetes Secrets are not encryption by
themselves; RBAC and encryption-at-rest controls still matter. This Secret holds
public-key userdata, never the private key.

## Multiple VMs and key rotation

Use one uniquely labelled VM and one Service per SSH endpoint. Do not select
multiple VMs with the same Service: a reconnect could land on a different guest
with a different host key.

Cloud-init keys are applied at first boot. Re-running the script updates the
Secret but **does not change authorized keys on a running guest**. For this
ephemeral demo, redeploy with the new public key, then recreate the instance:

```bash
bash AKS-KubeVirt-Demo/deploy-service-ssh.sh \
  "$HOME/.ssh/NEW_KEY.pub" YOUR_PUBLIC_IPV4/32
virtctl -n kubevirt-service-ssh restart fedora-ssh
```

This destroys guest changes and generates a new host key. Repeat trusted
verification before accepting a new fingerprint. Remove old known-host entries
with `ssh-keygen -R "$EXTERNAL_IP"` and `ssh-keygen -R '[127.0.0.1]:2222'`
**only after confirming the intentional recreation**. Persistent guests need
an explicit authorized-key update/revocation process instead.

## Troubleshooting and access checks

- **Pending public IP:** `kubectl -n kubevirt-service-ssh describe svc fedora-ssh`;
  check Azure permissions, public-IP quota and policies.
- **Empty EndpointSlice:** verify `app: fedora-ssh` on the launcher pod and
  `spec.template.metadata.labels` on the VM. Check VM events and node KVM capacity.
- **Timeout:** verify your current public egress IP is the allowed `/32`, your
  firewall permits TCP 22, and the VM/launcher pod is ready. Re-run deployment
  with your new `/32` if your VPN or public IP changes.
- **Permission denied (publickey):** use `fedora`, the matching private key and
  `IdentitiesOnly=yes`. Check cloud-init logs through a working API-tunnel SSH
  session; changing the Secret alone does not update a booted VM.
- **Guest initialization failure:** inspect `sudo cloud-init status --long`,
  `sudo journalctl -u sshd`, and `sudo sshd -t` through the tunnel. If no key login
  works, inspect `virtctl -n kubevirt-service-ssh console fedora-ssh` boot output,
  correct userdata and recreate this disposable VM. No console password is set.
- **Host key changed:** do not ignore the warning. Verify whether the VM was
  recreated or the public IP reused, then repeat fingerprint verification.

From your allowed workstation, verify key login succeeds. From another egress
IP it should time out. To confirm passwords cannot authenticate, try the command
below from the **allowed** IP; expect `Permission denied (publickey)`, not a
password prompt. A timeout tests networking, not authentication.

```bash
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive \
  "fedora@$EXTERNAL_IP"
```

## Cleanup

```bash
bash AKS-KubeVirt-Demo/cleanup-service-ssh.sh
```

Confirm the context and type the namespace when prompted. The script deletes
the Service first (allowing Azure to release its managed frontend/public IP),
then the dedicated namespace, VM and public-key Secret. It does not destroy
the existing AKS cluster, KubeVirt or other demos. Check the AKS node resource
group in Azure to confirm the demo public IP was released; never delete shared
load-balancer resources manually. Your local SSH key and known-host entries are
retained for you to remove when no longer needed. Do not use the main
[cluster cleanup script](./cleanup.sh) unless you intend to destroy the cluster.

## Local checks

```bash
bash AKS-KubeVirt-Demo/test-service-ssh.sh
shellcheck -S warning -e SC2034,SC2046,SC2207 AKS-KubeVirt-Demo/*-service-ssh.sh
yamllint -d '{extends: relaxed, rules: {line-length: {max: 200}}}' \
  AKS-KubeVirt-Demo/kubernetes-manifests/0[6-9]-ssh-*.yml
```

The local test uses a mock Kubernetes CLI; it does not deploy cloud resources.
Real guest startup, external reachability, denied-source access and Azure cleanup
must be checked against your actual cluster using the walkthrough above.

## References

- [KubeVirt Service objects](https://kubevirt.io/user-guide/network/service_objects/)
- [KubeVirt cloud-init](https://kubevirt.io/user-guide/user_workloads/startup_scripts/)
- [AKS Standard Load Balancer and source restrictions](https://learn.microsoft.com/azure/aks/load-balancer-standard)
