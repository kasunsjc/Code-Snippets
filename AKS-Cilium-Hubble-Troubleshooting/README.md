# AKS Cilium Hubble Troubleshooting

Troubleshoot AKS network issues with Cilium Hubble CLI and Hubble UI on Azure CNI powered by Cilium.

This demo provisions an AKS cluster with **Azure CNI powered by Cilium** and **Advanced Container Networking Services (ACNS)**, deploys Hubble UI, and walks through three realistic troubleshooting scenarios using the Hubble CLI and Hubble UI:

| # | Scenario | What breaks | Hubble signal |
|---|----------|-------------|---------------|
| 1 | Misconfigured network policy | Policy uses the Service port instead of the container port | `DROPPED` / `Policy denied` flows |
| 2 | Egress FQDN lockdown | Calls to a non-allowed external domain and a misspelled service | DNS queries, `NXDomain`, dropped egress to world |
| 3 | L7 HTTP policy | A disallowed HTTP path | `http-response` flows with `403` |

## Architecture

```mermaid
flowchart LR
    subgraph AKS["AKS (Azure CNI overlay + Cilium, ACNS)"]
        subgraph ns["namespace: hubble-demo"]
            FE[frontend<br/>curl loop] -->|HTTP :80 -> :8080| BE[backend<br/>go-httpbin x2]
            UC[untrusted-client] -.->|blocked| BE
        end
        subgraph ks["namespace: kube-system"]
            CA[cilium agents<br/>Hubble server] --> HR[hubble-relay]
            HR --> UI[hubble-ui]
        end
    end
    FE -->|DNS + HTTPS| EXT[(api.github.com<br/>www.microsoft.com)]
    CLI[Hubble CLI<br/>localhost:4245] -->|mTLS port-forward| HR
    Browser[Browser<br/>localhost:12000] -->|port-forward| UI
```

## Folder structure

```text
AKS-Cilium-Hubble-Troubleshooting/
├── deploy.sh                 # Terraform apply + Hubble UI + demo app
├── hubble-connect.sh         # Hubble CLI mTLS config + port-forwards (relay & UI)
├── cleanup.sh                # Terraform destroy + local state/provider/cert cleanup
├── kubernetes-manifests/
│   ├── 00-hubble-ui.yaml
│   ├── 01-demo-app.yaml
│   ├── 02-scenario1-broken-policy.yaml
│   ├── 03-scenario1-fixed-policy.yaml
│   ├── 04-scenario2-fqdn-egress-policy.yaml
│   └── 05-scenario3-l7-http-policy.yaml
└── terraform/
    ├── versions.tf
    ├── variables.tf
    ├── main.tf
    ├── outputs.tf
    └── terraform.tfvars.example
```

## What gets deployed

- Resource group `rg-hubble-demo`
- AKS cluster `aks-hubble-demo`
  - Azure CNI overlay, `network_data_plane = cilium`, `network_policy = cilium`
  - ACNS observability (Hubble) and security enabled
  - Advanced network policies set to `L7` (needed for DNS/FQDN and HTTP visibility)
  - Custom node resource group `rg-hubble-demo-nodes`
- Hubble UI (`kube-system/hubble-ui`)
- Sample workloads in the `hubble-demo` namespace

## Prerequisites

- Azure subscription and Azure CLI (`az login`)
- Terraform >= 1.6
- kubectl
- Hubble CLI

AzureRM 4 requires an explicit subscription ID. After `az login`, select the
subscription to use and export its ID in every shell where you run `deploy.sh`
or `cleanup.sh`:

```bash
az account set --subscription "<subscription-id-or-name>"
export ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
```

Install the Hubble CLI (macOS):

```bash
brew install hubble
```

Linux:

```bash
HUBBLE_VERSION=$(curl -s https://raw.githubusercontent.com/cilium/hubble/master/stable.txt)
HUBBLE_ARCH=amd64; [ "$(uname -m)" = "aarch64" ] && HUBBLE_ARCH=arm64
curl -L --fail --remote-name-all https://github.com/cilium/hubble/releases/download/$HUBBLE_VERSION/hubble-linux-${HUBBLE_ARCH}.tar.gz{,.sha256sum}
sha256sum --check hubble-linux-${HUBBLE_ARCH}.tar.gz.sha256sum
sudo tar xzvfC hubble-linux-${HUBBLE_ARCH}.tar.gz /usr/local/bin
rm hubble-linux-${HUBBLE_ARCH}.tar.gz{,.sha256sum}
```

## Deploy

```bash
# Optional: customise names/region
cp terraform/terraform.tfvars.example terraform/terraform.tfvars

./deploy.sh
```

Verify Cilium and Hubble:

```bash
kubectl get pods -n kube-system -l k8s-app=cilium
kubectl get pods -n kube-system -l k8s-app=hubble-relay
kubectl get pods -n kube-system -l k8s-app=hubble-ui
kubectl get pods -n hubble-demo
```

## Connect to Hubble

ACNS secures Hubble relay with mTLS. `hubble-connect.sh` extracts the client certificates from the `hubble-relay-client-certs` secret, configures the Hubble CLI, and port-forwards:

- Hubble relay → `localhost:4245`
- Hubble UI → `http://localhost:12000`

```bash
./hubble-connect.sh   # leave this running in its own terminal
```

In a second terminal:

```bash
hubble status
hubble observe -n hubble-demo --last 20
```

Open `http://localhost:12000` and select the `hubble-demo` namespace to see the **service map**. With no policies yet, every flow is `FORWARDED` (green) and `untrusted-client` can reach `backend`.

Watch the application's own view in another terminal:

```bash
kubectl logs -n hubble-demo deploy/frontend -f
kubectl logs -n hubble-demo deploy/untrusted-client -f
```

## Scenario 1 – A network policy that drops everything

A teammate wants to allow only `frontend` → `backend`. They write a policy using the **Service port (80)**:

```bash
kubectl apply -f kubernetes-manifests/02-scenario1-broken-policy.yaml
```

The frontend logs now show `http://backend/... -> FAILED`. Use Hubble to find out why:

```bash
# Only dropped flows in the namespace
hubble observe -n hubble-demo --verdict DROPPED --last 20

# Narrow to the backend pods
hubble observe -n hubble-demo --to-label app=backend --verdict DROPPED -f

# Policy verdict events show which direction/port was evaluated
hubble observe -n hubble-demo --type policy-verdict --last 20
```

Example output:

```text
hubble-demo/frontend-xxxx:51234 (ID:12345) <> hubble-demo/backend-yyyy:8080 (ID:23456) policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
hubble-demo/frontend-xxxx:51234 (ID:12345) <> hubble-demo/backend-yyyy:8080 (ID:23456) Policy denied DROPPED (TCP Flags: SYN)
```

The key detail: the drop is on **port 8080**. Cilium enforces policy **after** Service load-balancing (DNAT), so the policy must reference the **container port**, not the Service port.

In **Hubble UI** the `frontend → backend` edge turns red; click it to see the `Policy denied` drop reason.

Apply the fix:

```bash
kubectl apply -f kubernetes-manifests/03-scenario1-fixed-policy.yaml

hubble observe -n hubble-demo --to-label app=backend --last 20
```

`frontend` flows are `FORWARDED` again, while `untrusted-client` stays `DROPPED` — exactly the intended behaviour:

```bash
hubble observe -n hubble-demo --from-label app=untrusted-client --verdict DROPPED --last 10
```

## Scenario 2 – DNS and egress (FQDN) troubleshooting

Lock down `frontend` egress so it can only reach DNS, `backend`, and `api.github.com`:

```bash
kubectl apply -f kubernetes-manifests/04-scenario2-fqdn-egress-policy.yaml
```

The DNS rule in the policy routes lookups through Cilium's DNS proxy, which makes DNS visible in Hubble:

```bash
# All DNS queries/responses from frontend
hubble observe -n hubble-demo --from-label app=frontend --protocol dns --last 30

# DNS responses to frontend (look for NXDomain on backend-typo)
hubble observe -n hubble-demo --to-label app=frontend --protocol dns -f
```

Example:

```text
hubble-demo/frontend-xxxx:43210 -> kube-system/coredns-zzzz:53 dns-request proxy FORWARDED (DNS Query backend-typo.hubble-demo.svc.cluster.local. A)
kube-system/coredns-zzzz:53 -> hubble-demo/frontend-xxxx:43210 dns-response proxy FORWARDED (DNS Answer RCode: Non-Existent Domain TTL: 4294967295 (Proxy backend-typo.hubble-demo.svc.cluster.local. A))
```

`NXDomain` immediately tells you the failure is a name typo, not a network block.

Now find the blocked external call:

```bash
# Egress drops from frontend
hubble observe -n hubble-demo --from-label app=frontend --verdict DROPPED --last 20

# Drops to a specific FQDN
hubble observe --from-namespace hubble-demo --to-fqdn "www.microsoft.com" --last 20

# Allowed traffic to the approved FQDN
hubble observe --from-namespace hubble-demo --to-fqdn "api.github.com" --verdict FORWARDED --last 20
```

> **Note:** `-n/--namespace` matches source **or** destination namespace, so Hubble rejects it together with `--to-fqdn`. Use `--from-namespace` (or `--from-label`) instead.

In **Hubble UI**, `api.github.com` and `www.microsoft.com` appear as `world` identities; the `www.microsoft.com` edge shows dropped flows.

## Scenario 3 – L7 HTTP visibility and 403s

Replace the L4 `backend-ingress` policy with an L7 policy that only allows `GET /get` and `GET /status/*`:

```bash
kubectl apply -f kubernetes-manifests/05-scenario3-l7-http-policy.yaml
```

The frontend logs now show `http://backend/headers -> 403`. The TCP connection is accepted, so `--verdict DROPPED` alone won't explain it — look at HTTP flows:

```bash
# All HTTP flows to backend
hubble observe -n hubble-demo --protocol http --last 30

# Only 403 responses
hubble observe -n hubble-demo --http-status 403 -f

# Only the denied requests
hubble observe -n hubble-demo --protocol http --verdict DROPPED --last 20

# Full JSON for a single flow (method, URL, latency, headers)
hubble observe -n hubble-demo --protocol http --last 1 -o json
```

Example:

```text
hubble-demo/frontend-xxxx:39876 -> hubble-demo/backend-yyyy:8080 http-request DROPPED (HTTP/1.1 GET http://backend/headers)
hubble-demo/backend-yyyy:8080 <- hubble-demo/frontend-xxxx:39876 http-response FORWARDED (HTTP/1.1 403 0ms (GET http://backend/headers))
hubble-demo/frontend-xxxx:39876 -> hubble-demo/backend-yyyy:8080 http-request FORWARDED (HTTP/1.1 GET http://backend/get)
hubble-demo/backend-yyyy:8080 <- hubble-demo/frontend-xxxx:39876 http-response FORWARDED (HTTP/1.1 200 2ms (GET http://backend/get))
```

In **Hubble UI**, select the `backend` service and open the flows table: the **L7 info** column shows method, path and status code for every request.

> **Note:** Cilium policies are additive. Scenario 3 reuses the policy name `backend-ingress` so it **replaces** the L4 allow from Scenario 1 — if a broader L3/L4 allow remained, it would bypass the L7 rules.

## Hubble CLI cheat sheet

| Goal | Command |
|------|---------|
| Live flows in a namespace | `hubble observe -n <ns> -f` |
| Flows for one pod | `hubble observe --pod <ns>/<pod>` |
| Only drops | `hubble observe --verdict DROPPED` |
| Policy decisions | `hubble observe --type policy-verdict` |
| Traffic between two apps | `hubble observe --from-label app=a --to-label app=b` |
| DNS traffic | `hubble observe --protocol dns` |
| HTTP traffic | `hubble observe --protocol http` |
| HTTP errors | `hubble observe --http-status 403` (or `5+`) |
| Traffic to an external name | `hubble observe --from-namespace <ns> --to-fqdn "*.github.com"` |
| Port-specific | `hubble observe --port 8080` |
| Machine-readable | `hubble observe -o json` |

## Reset between demo runs

```bash
kubectl delete cnp -n hubble-demo --all
```

## Cleanup

```bash
./cleanup.sh
```

The script runs `terraform destroy`, removes the kubeconfig context, deletes the local `.certs` folder, Terraform state files, and the `.terraform` provider folder.

To remove only Hubble UI from a cluster you keep:

```bash
kubectl delete -f kubernetes-manifests/00-hubble-ui.yaml
```

## References

- [Advanced Container Networking Services overview](https://learn.microsoft.com/azure/aks/advanced-container-networking-services-overview)
- [Set up container network logs (Hubble CLI and UI)](https://learn.microsoft.com/azure/aks/how-to-configure-container-network-logs)
- [Configure FQDN filtering policies](https://learn.microsoft.com/azure/aks/how-to-apply-fqdn-filtering-policies)
- [Configure Layer 7 policies](https://learn.microsoft.com/azure/aks/how-to-apply-l7-policies)
- [Cilium Hubble documentation](https://docs.cilium.io/en/stable/observability/hubble/)
