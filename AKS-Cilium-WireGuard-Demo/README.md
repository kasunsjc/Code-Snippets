# AKS Cilium WireGuard Encryption Demo

Compare cross-node pod traffic before and after enabling AKS Cilium WireGuard encryption.

This lab provisions its own Azure CNI Overlay AKS cluster with Cilium and ACNS security using the Terraform configuration in this folder. It sends deliberately non-sensitive HTTP traffic directly between two pods. Capture on the **source node's network interface**, first without encryption and then with WireGuard enabled. Do not use a production cluster.

## Prerequisites and limitations

- An Azure subscription with permission and quota for a resource group, two Linux nodes, AKS and ACNS. Use a disposable subscription/resource group and check [AKS pricing](https://azure.microsoft.com/pricing/details/kubernetes-service/) and current ACNS pricing/eligibility in the [ACNS documentation](https://learn.microsoft.com/en-us/azure/aks/advanced-container-networking-services-overview). The Terraform here provisions only the resource group and AKS cluster (two billable Linux nodes); it does not create Azure Monitor or Grafana resources.
- Terraform 1.6+, Azure CLI 2.71.0+ with `az aks update --help` listing `--acns-transit-encryption-type`, `kubectl`, and `jq`. Log in with `az login`, select the subscription with `az account set --subscription <subscription>`, and export `ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"`.
- Azure CNI **Overlay** powered by Cilium, Kubernetes **1.29 or later**, ACNS security enabled, and at least two schedulable Linux nodes. Select a currently supported Kubernetes version available in your region; the Terraform example defaults to the AKS recommended version. Record the actual version below. WireGuard is off by default, including with ACNS.
- Allow node-to-node UDP **51871** in any relevant NSGs/firewalls. Image pulls need outbound access. Node debugging requires Kubernetes RBAC permission to create privileged debug pods and access to a Linux node; this is highly privileged. Only use the provided test data, never real application traffic.
- WireGuard encrypts traffic between Cilium-managed pods on **different nodes**, not same-node traffic, host-network pods, or node-originated traffic. It is not FIPS compliant. It does not conceal node addresses, UDP ports, timing, or packet sizes. See [Microsoft's deployment guide](https://learn.microsoft.com/en-us/azure/aks/how-to-apply-wireguard) and [limitations](https://learn.microsoft.com/en-us/azure/aks/container-network-security-wireguard-encryption-concepts).

## 1. Provision and verify the baseline

From the repository root, enter this demo folder and use a fresh Terraform state with the default names (`rg-aks-wireguard-demo`, `aks-wireguard-demo`). Do not reuse a state containing resources you need to keep. Terraform explicitly sets the AKS node resource group to `rg-aks-wireguard-demo-nodes`. ACNS security is enabled at cluster creation; WireGuard itself remains disabled for the baseline and is enabled in step 3.

```bash
cd AKS-Cilium-WireGuard-Demo
export TF_DIR="$PWD/terraform"
# Optional: customize the region, VM size or resource names.
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
terraform -chdir="$TF_DIR" init
terraform -chdir="$TF_DIR" apply
export RG="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
export CLUSTER="$(terraform -chdir="$TF_DIR" output -raw cluster_name)"
az aks get-credentials --resource-group "$RG" --name "$CLUSTER"

az aks show -g "$RG" -n "$CLUSTER" \
  --query '{version:kubernetesVersion,network:networkProfile}' -o json
kubectl get nodes -o wide
```

Confirm `networkPlugin: azure`, `networkPluginMode: overlay`, `networkDataplane: cilium`, ACNS security enabled, at least two Ready nodes, and a supported version. Record the version and inspect `networkProfile.advancedNetworking.security.transitEncryption` in the output: it must indicate no encryption (None, or unset on a fresh cluster). If the configuration is already WireGuard, stop and use a fresh cluster; do not silently disable encryption on a shared cluster.

```bash
kubectl apply -f workload.yaml
kubectl wait -n wireguard-demo --for=condition=Ready pod/server pod/client --timeout=180s
kubectl get pods -n wireguard-demo -o wide

export CLIENT_NODE="$(kubectl get pod client -n wireguard-demo -o jsonpath='{.spec.nodeName}')"
export SERVER_NODE="$(kubectl get pod server -n wireguard-demo -o jsonpath='{.spec.nodeName}')"
export CLIENT_IP="$(kubectl get pod client -n wireguard-demo -o jsonpath='{.status.podIP}')"
export SERVER_IP="$(kubectl get pod server -n wireguard-demo -o jsonpath='{.status.podIP}')"
export SERVER_NODE_IP="$(kubectl get node "$SERVER_NODE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
printf 'client=%s (%s) server=%s (%s) server-node-ip=%s\n' \
  "$CLIENT_NODE" "$CLIENT_IP" "$SERVER_NODE" "$SERVER_IP" "$SERVER_NODE_IP"
test -n "$CLIENT_NODE" && test -n "$SERVER_NODE" && test "$CLIENT_NODE" != "$SERVER_NODE"
kubectl exec -n wireguard-demo client -- curl -fsS "http://$SERVER_IP:8080/"
```

The last request should return `wireguard-demo-response`. If the client remains Pending, check node capacity and the required anti-affinity; do not proceed unless the pods are on different nodes. Direct pod IPs avoid Service load balancing and keep the same endpoints for both captures.

## 2. Capture unencrypted traffic

Keep the variables above in this terminal. This creates a temporary privileged node-debug pod using `netshoot` and chooses the host interface routed to the server node. Start the capture, then use a **second terminal** to send requests. The filter shows HTTP between these pod IPs or WireGuard UDP to the server node; capturing on `any` or a pod veth can show plaintext even when on-the-wire encryption is enabled.

```bash
kubectl debug -n default "node/$CLIENT_NODE" -it --image=nicolaka/netshoot:v0.13 --profile=sysadmin -- \
  sh -c 'iface=$(ip route get "$1" | awk "{for(i=1;i<=NF;i++) if (\$i==\"dev\") {print \$(i+1); exit}}");
    echo "Capturing on $iface"; test -n "$iface" || exit 1;
    exec tcpdump -i "$iface" -nn -s 0 -A "((host $2 and host $3) and tcp port 8080) or (host $1 and udp port 51871)"' \
  -- "$SERVER_NODE_IP" "$CLIENT_IP" "$SERVER_IP"
```

Wait for `listening on ...`. In a second terminal at the repository root:

```bash
SERVER_IP="$(kubectl get pod server -n wireguard-demo -o jsonpath='{.status.podIP}')"
kubectl exec -n wireguard-demo client -- \
  curl -fsS "http://$SERVER_IP:8080/?marker=wireguard-demo-plaintext"
```

Expected response: `wireguard-demo-response`. Stop tcpdump with Ctrl+C. A sanitized illustrative excerpt (addresses differ):

```text
IP 192.168.0.10.42100 > 192.168.1.12.8080: Flags [P.], ...
GET /?marker=wireguard-demo-plaintext HTTP/1.1
...
wireguard-demo-response
```

The pod IPs, TCP port, HTTP marker and response identify the unencrypted inner traffic. Azure CNI Overlay routes cross-node pod traffic without an additional tunnel in this configuration. If the marker is missing, repeat while the capture is running and resolve the issue before proceeding.

## 3. Enable and verify WireGuard

Enabling WireGuard restarts the Cilium agents on all nodes and may temporarily interrupt traffic. The setting affects the entire cluster. Do not run Terraform apply while testing: the CLI update changes the live cluster outside Terraform's configuration and a later apply may reconcile it.

```bash
az aks update -g "$RG" -n "$CLUSTER" --enable-acns \
  --acns-transit-encryption-type WireGuard
kubectl rollout status -n kube-system daemonset/cilium --timeout=10m
az aks show -g "$RG" -n "$CLUSTER" \
  --query 'networkProfile.advancedNetworking.security' -o json
```

Confirm the live security configuration reports WireGuard. Check the Cilium agent on **each** workload node, not just an arbitrary DaemonSet replica:

```bash
for node in "$CLIENT_NODE" "$SERVER_NODE"; do
  agent="$(kubectl get pods -n kube-system -l k8s-app=cilium \
    --field-selector "spec.nodeName=$node" -o jsonpath='{.items[0].metadata.name}')"
  echo "Node $node, agent $agent"
  kubectl exec -n kube-system "$agent" -- cilium-dbg debuginfo --output json | jq '.encryption'
done
```

Expect a WireGuard interface (`cilium_wg0`), listen port `51871`, and at least one peer. After sending traffic, check for a recent handshake and increasing transfer counters for the other node. Field layout and output may vary by Cilium version. Do not publish peer keys or raw debug output.

## 4. Repeat the capture

Confirm `kubectl get pods -n wireguard-demo -o wide` still shows the same nodes and IPs. If a pod moved or was replaced, re-export **all** node/IP variables from step 1 and repeat the baseline on a fresh cluster for a fair comparison. Run the exact capture command from step 2 again, and while it is listening repeat the same curl request in the second terminal.

Expected response is still `wireguard-demo-response`. On the physical interface, the test flow should now produce UDP packets between node IPs on port 51871, without the HTTP marker or the inner pod IPs in the captured payload:

```text
IP 10.0.0.4.51871 > 10.0.0.5.51871: UDP, length ...
```

These are illustrative addresses, not a real capture. UDP alone is not proof: combine the live AKS setting, both Cilium agents' WireGuard peer/transfer status, successful identical requests, and the before/after interface captures. Other workloads may also generate WireGuard packets. WireGuard protects the payload across nodes; plaintext is still visible inside the endpoints and may be visible on virtual interfaces before encryption or after decryption.

## Cleanup

The following destroys **everything in this demo's Terraform state**, including the AKS cluster and resource group. Confirm the subscription, state and resource names first. Stop tcpdump; remove the workload and node-debug pods while the cluster exists. Debug pod names are printed by `kubectl debug`; inspect and delete only those created for this lab.

```bash
kubectl delete namespace wireguard-demo
kubectl get pods -n default | grep node-debugger || true
read -r -p "Debug pod name to delete: " DEBUG_POD
kubectl delete pod -n default "$DEBUG_POD"  # repeat for this lab's debug pods
bash ./cleanup.sh
```

The cleanup script removes local Terraform state and provider files only after `terraform destroy` succeeds. If destroy fails, it retains state so you can resolve the failure and retry. Remove any capture output saved locally; never commit captures, kubeconfig, or state. Check Azure for any remaining billable resources.

## Troubleshooting

- **Pending client:** verify two Ready, schedulable Linux nodes, capacity and anti-affinity with `kubectl describe pod -n wireguard-demo client`.
- **No HTTP in baseline:** check curl output, pod IPs and different nodes; ensure the debug pod uses the source node's routed physical interface and start tcpdump before curl. `kubectl debug` may require newer kubectl or privileged RBAC.
- **No encrypted UDP or handshake:** confirm the update and rollout completed, both agents report WireGuard peers, and UDP 51871 is allowed between node IPs. Recheck node/IP variables after a rollout. Check `kubectl logs -n kube-system "$agent"` and the [Microsoft guide](https://learn.microsoft.com/en-us/azure/aks/how-to-apply-wireguard).
- **Curl fails after enablement:** allow the rollout to finish and inspect pod readiness, Cilium health and network policy; do not conclude encryption works from a failed flow.
