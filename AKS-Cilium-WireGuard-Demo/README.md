# AKS Cilium WireGuard Encryption Demo

Compare cross-node pod traffic before and after enabling AKS Cilium WireGuard encryption.

This lab provisions its own Azure CNI Overlay AKS cluster with Cilium and ACNS security using the Terraform configuration in this folder. It sends deliberately non-sensitive HTTP traffic directly between two pods. Capture on the **source node's network interface**, first without encryption and then with WireGuard enabled. Do not use a production cluster.

## Architecture

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrow labels are double-quoted, all subgraphs closed by end, ids unique -->
```mermaid
flowchart LR
    subgraph Cluster["AKS - Azure CNI Overlay with Cilium and ACNS"]
        subgraph ClientNode["Linux node 1"]
            ClientPod["Client pod - curl"]
            SourceCilium["Cilium dataplane"]
            SourceNic["Source node network interface"]
            Capture["Node debug pod - tcpdump"]
        end
        subgraph ServerNode["Linux node 2"]
            DestinationNic["Destination node network interface"]
            DestinationCilium["Cilium dataplane"]
            ServerPod["Server pod - BusyBox HTTP"]
        end
    end

    ClientPod -->|"HTTP over TCP 8080"| SourceCilium
    SourceCilium --> SourceNic
    SourceNic -->|"Before: plaintext TCP 8080"| DestinationNic
    SourceNic -->|"After: WireGuard UDP 51871"| DestinationNic
    DestinationNic --> DestinationCilium
    DestinationCilium -->|"HTTP over TCP 8080"| ServerPod
    SourceNic -.-> Capture
```

The client sends the same HTTP request directly to the server pod IP in both runs. `tcpdump` listens on the source node's network interface: before enabling WireGuard, it can read the HTTP marker; afterward, it sees the outer UDP packets between node IPs. The server still receives HTTP after the destination node decrypts the traffic.

## Prerequisites and limitations

- An Azure subscription with permission and quota for a resource group, two Linux nodes, AKS and ACNS. Use a disposable subscription/resource group and check [AKS pricing](https://azure.microsoft.com/pricing/details/kubernetes-service/) and current ACNS pricing/eligibility in the [ACNS documentation](https://learn.microsoft.com/en-us/azure/aks/advanced-container-networking-services-overview). The Terraform here provisions only the resource group and AKS cluster (two billable Linux nodes); it does not create Azure Monitor or Grafana resources.
- Terraform 1.6+, Azure CLI 2.71.0+ with `az aks update --help` listing `--acns-transit-encryption-type`, `kubectl`, and `jq`. Log in with `az login` and select the demo subscription with `az account set --subscription <subscription>`. `deploy.sh` uses that subscription unless you explicitly set `ARM_SUBSCRIPTION_ID`.
- Azure CNI **Overlay** powered by Cilium, Kubernetes **1.29 or later**, ACNS security enabled, and at least two schedulable Linux nodes. Select a currently supported Kubernetes version available in your region; the Terraform example defaults to the AKS recommended version. Record the actual version below. WireGuard is off by default, including with ACNS.
- Allow node-to-node UDP **51871** in any relevant NSGs/firewalls. Image pulls need outbound access. Node debugging requires Kubernetes RBAC permission to create privileged debug pods and access to a Linux node; this is highly privileged. Only use the provided test data, never real application traffic.
- WireGuard encrypts traffic between Cilium-managed pods on **different nodes**, not same-node traffic, host-network pods, or node-originated traffic. It is not FIPS compliant. It does not conceal node addresses, UDP ports, timing, or packet sizes. See [Microsoft's deployment guide](https://learn.microsoft.com/en-us/azure/aks/how-to-apply-wireguard) and [limitations](https://learn.microsoft.com/en-us/azure/aks/container-network-security-wireguard-encryption-concepts).

## 1. Provision and verify the baseline

From the repository root, enter this demo folder. Like the neighboring [ACNS Cilium demo](../AKS-ACNS-Cilium-Terraform/), this lab uses `deploy.sh` and `cleanup.sh` to manage a dedicated Terraform cluster. Use a fresh state and resource names that aren't already in use. The defaults are `rg-aks-wireguard-demo`, `aks-wireguard-demo`, and `rg-aks-wireguard-demo-nodes`. ACNS security is enabled at creation; WireGuard remains disabled until step 3.

```bash
cd AKS-Cilium-WireGuard-Demo
# Optional: customize the region, VM size or resource names.
# cp terraform/terraform.tfvars.example terraform/terraform.tfvars
./deploy.sh
```

Check the subscription shown by the script before approving Terraform. Both scripts use `~/.kube/config`, ignoring any inherited `KUBECONFIG` override. Deployment adds the AKS credentials and selects the lab context. If your terminal has its own override, run `unset KUBECONFIG` there before running the walkthrough's `kubectl` commands. Run the printed `export ARM_SUBSCRIPTION_ID=...` command to pin the subscription for the remaining steps.

```bash
RG="$(terraform -chdir=terraform output -raw resource_group_name)"
CLUSTER="$(terraform -chdir=terraform output -raw cluster_name)"
NODE_RG="$(terraform -chdir=terraform output -raw node_resource_group_name)"
```

The script asks for Terraform approval, prints the AKS version, checks for Azure CNI Overlay with Cilium and ACNS security, and refuses to deploy the workload unless `networkProfile.advancedNetworking.security.transitEncryption.type` is `None` or unset. Record the version shown in the output. If upgrading an initialized copy of the demo, run `terraform -chdir=terraform init -upgrade` to refresh the AzureRM provider.

```bash
pod_endpoints() {
  kubectl get pods -n wireguard-demo client server --sort-by=.metadata.name \
    -o jsonpath='{range .items[*]}{.spec.nodeName}{" "}{.status.podIP}{"\n"}{end}'
}
BASELINE_ENDPOINTS="$(pod_endpoints)"
{
  read -r CLIENT_NODE CLIENT_IP
  read -r SERVER_NODE SERVER_IP
} <<< "$BASELINE_ENDPOINTS"
CLIENT_NODE_IP="$(kubectl get node "$CLIENT_NODE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
SERVER_NODE_IP="$(kubectl get node "$SERVER_NODE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
printf 'client=%s (%s) on %s; server=%s (%s) on %s\n' \
  "$CLIENT_NODE" "$CLIENT_IP" "$CLIENT_NODE_IP" "$SERVER_NODE" "$SERVER_IP" "$SERVER_NODE_IP"
```

Confirm the pods are on **different nodes** and all four IP addresses are present before continuing. Required pod anti-affinity keeps the client and server apart; using the server pod IP directly avoids Service load balancing.

## 2. Capture unencrypted traffic

Keep the variables above in terminal A. This creates a privileged node-debug pod in the demo namespace and chooses the host interface routed to the server node. The same filter matches inner HTTP between the two pod IPs and outer WireGuard UDP between the two node IPs. Capturing on `any` or on a pod veth can show plaintext even when on-the-wire encryption is enabled.

```bash
kubectl debug -n wireguard-demo "node/$CLIENT_NODE" -it \
  --image=nicolaka/netshoot:v0.13 --profile=sysadmin -- \
  sh -ec '
    route=$(ip -4 route get "$1")
    iface=$(printf "%s\n" "$route" | awk "{for(i=1;i<=NF;i++) if (\$i==\"dev\") {print \$(i+1); exit}}")
    if [ -z "$iface" ]; then echo "Could not find the host interface" >&2; exit 1; fi
    exec tcpdump -i "$iface" -p -nn -l -s 0 -A \
      "(host $2 and host $3 and tcp port 8080) or (host $1 and host $4 and udp port 51871)"
  ' -- "$SERVER_NODE_IP" "$CLIENT_IP" "$SERVER_IP" "$CLIENT_NODE_IP"
```

Wait for `listening on ...`. In terminal B, confirm `kubectl config current-context` shows the lab cluster name before sending traffic:

```bash
SERVER_IP="$(kubectl get pod server -n wireguard-demo -o jsonpath='{.status.podIP}')"
for request in 1 2 3 4 5; do
  kubectl exec -n wireguard-demo client -- \
    curl -fsS --max-time 5 "http://$SERVER_IP:8080/?marker=wireguard-demo-plaintext" || break
done
```

Expect five `wireguard-demo-response` lines. Stop tcpdump with Ctrl+C. A sanitized illustrative excerpt (addresses differ):

```text
IP 192.168.0.10.42100 > 192.168.1.12.8080: Flags [P.], ...
GET /?marker=wireguard-demo-plaintext HTTP/1.1
...
wireguard-demo-response
```

The pod IPs, TCP port, HTTP marker and response identify the unencrypted inner traffic. Azure CNI Overlay routes cross-node pod traffic without an additional tunnel in this configuration. If the marker is missing, repeat while the capture is running and resolve the issue before proceeding.

## 3. Enable and verify WireGuard

Enabling WireGuard restarts the Cilium agents on all nodes and may temporarily interrupt traffic. Run the following in terminal A. Microsoft’s documented `--enable-acns` update can enable ACNS observability as well as security; it does not provision a separate monitoring workspace. Do not run Terraform apply again during the lab: the CLI update changes the cluster outside Terraform.

```bash
az aks update --subscription "$ARM_SUBSCRIPTION_ID" -g "$RG" -n "$CLUSTER" \
  --enable-acns --acns-transit-encryption-type WireGuard --output none
kubectl rollout status -n kube-system daemonset/cilium --timeout=10m
az aks show --subscription "$ARM_SUBSCRIPTION_ID" -g "$RG" -n "$CLUSTER" \
  --query 'networkProfile.advancedNetworking.security.transitEncryption.type' -o tsv
```

Confirm the live setting reports `WireGuard`. Check each workload node's Cilium agent. The output below selects only the peer for the other workload node and omits keys and allowed IPs:

```bash
show_peer() (
  set -euo pipefail
  agent="$(kubectl get pods -n kube-system -l k8s-app=cilium \
    --field-selector "spec.nodeName=$1" -o jsonpath='{.items[0].metadata.name}')"
  printf 'Node %s, peer %s\n' "$1" "$2"
  kubectl exec -n kube-system "$agent" -- cilium-dbg debuginfo --output json |
    jq -e --arg endpoint "$2:51871" '
      .encryption.wireguard.interfaces[]
      | select(.name == "cilium_wg0" and ."listen-port" == 51871)
      | .peers[]
      | select(.endpoint == $endpoint)
      | {endpoint, "last-handshake-time", "transfer-rx", "transfer-tx"}
    '
)
show_peer "$CLIENT_NODE" "$SERVER_NODE_IP"
show_peer "$SERVER_NODE" "$CLIENT_NODE_IP"
```

If the peer isn't ready yet, wait briefly and retry. Note the initial transfer counters for comparison after the encrypted capture.

## 4. Repeat the capture

Run `pod_endpoints` in terminal A and compare its output with `printf '%s\n' "$BASELINE_ENDPOINTS"`. If a node or pod IP changed, or a node's internal IP changed, clean up and start again so both captures use the same path. Run the same capture command from step 2 in terminal A, then repeat the same five requests in terminal B.

Expected response is still `wireguard-demo-response`. On the physical interface, the test flow should now produce UDP packets between node IPs on port 51871, without the HTTP marker or the inner pod IPs in the captured payload:

```text
IP 10.0.0.4.51871 > 10.0.0.5.51871: UDP, length ...
```

Stop tcpdump and rerun both `show_peer` calls. Check for a recent handshake and higher `transfer-rx` and `transfer-tx` values. UDP alone is not proof: combine the live AKS setting, both agents' peer status, successful identical requests, and the switch from visible HTTP to WireGuard UDP on the same host interface. Other workloads may also increase the counters. Plaintext is still visible inside the endpoints and may be visible on virtual interfaces before encryption or after decryption.

## Cleanup

The following destroys **everything in this demo's Terraform state**, including the AKS cluster and resource group. Stop tcpdump first. Cleanup reads the subscription from Terraform state, so no `ARM_SUBSCRIPTION_ID` export is needed. It shows the subscription before asking for confirmation and refuses to proceed if an existing override points elsewhere.

```bash
./cleanup.sh
```

If you still have `ARM_SUBSCRIPTION_ID`, `RG`, and `NODE_RG` from the setup terminal, verify that both resource groups are gone:

```bash
az group exists --subscription "$ARM_SUBSCRIPTION_ID" --name "$RG"
az group exists --subscription "$ARM_SUBSCRIPTION_ID" --name "$NODE_RG"
```

Both checks should print `false`. After `terraform destroy` succeeds, the script removes the matching lab context from `~/.kube/config` and deletes its cluster and user entries only if no remaining context uses them. It clears the current context if it was the lab, so select your next context explicitly. It also removes local Terraform state, provider files, and any old demo-local kubeconfig. If destroy fails, those files and entries are retained so you can retry. Remove any locally saved capture output; never commit captures, kubeconfig, or state.

## Troubleshooting

- **Pending client:** verify two Ready, schedulable Linux nodes, capacity and anti-affinity with `kubectl describe pod -n wireguard-demo client`.
- **No HTTP in baseline:** check curl output, pod IPs and different nodes; ensure the debug pod uses the source node's routed physical interface and start tcpdump before curl. `kubectl debug` may require newer kubectl or privileged RBAC.
- **No encrypted UDP or handshake:** confirm the update and rollout completed, both agents report WireGuard peers, and UDP 51871 is allowed between node IPs. Recheck node/IP variables after a rollout. Use `kubectl get pods -n kube-system -l k8s-app=cilium -o wide` to find the agent for the affected node, then inspect its logs or consult the [Microsoft guide](https://learn.microsoft.com/en-us/azure/aks/how-to-apply-wireguard).
- **Curl fails after enablement:** allow the rollout to finish and inspect pod readiness, Cilium health and network policy; do not conclude encryption works from a failed flow.
