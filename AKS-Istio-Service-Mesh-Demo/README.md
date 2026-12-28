# AKS Istio Service Mesh Add-on Deep Dive

A hands-on deep dive into the **Istio-based service mesh add-on for Azure Kubernetes Service (AKS)**: what it actually installs, mutual TLS, traffic management (canary/weighted routing, header-based routing, fault injection), zero-trust authorization policies, ingress, observability, and — critically — where the managed add-on's guardrails stop and when you should reach for a self-managed, open-source Istio install instead.

> **Not to be confused with:** the [`AKS-Istio-Gateway-API`](../AKS-Istio-Gateway-API/README.md) demo in this repo, which covers the **App Routing (Istio) add-on** — a lightweight, ingress-only Envoy gateway with no sidecars, no mesh, and no CRDs. This demo covers the full **Istio service mesh add-on**: sidecar injection, `istiod`, mTLS everywhere, and the complete Istio CRD surface. See [When to choose which](#when-to-choose-which) for a side-by-side comparison of all three options (App Routing Istio, the mesh add-on, and self-managed OSS Istio).

> **References:**
> [Istio-based service mesh add-on for AKS](https://learn.microsoft.com/azure/aks/istio-about) ·
> [Deploy the add-on](https://learn.microsoft.com/azure/aks/istio-deploy-addon) ·
> [Upgrade the add-on](https://learn.microsoft.com/azure/aks/istio-upgrade) ·
> [Performance & scaling](https://learn.microsoft.com/azure/aks/istio-scale) ·
> [`azurerm_kubernetes_cluster` `service_mesh_profile`](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/kubernetes_cluster)

---

## What this demo builds

```mermaid
graph TB
    subgraph Azure["Azure Resource Group"]
        subgraph AKS["AKS Cluster (service_mesh_profile.mode = Istio)"]
            subgraph MeshSys["aks-istio-system namespace"]
                Istiod["istiod (control plane)<br/>revision: asm-X-Y"]
            end
            subgraph MeshIngress["aks-istio-ingress namespace"]
                GW["aks-istio-ingressgateway-external<br/>(Envoy, HPA-managed)"]
            end
            subgraph Bookinfo["bookinfo namespace (istio.io/rev=asm-X-Y label)"]
                PP["productpage + sidecar"]
                RV1["reviews-v1 + sidecar"]
                RV2["reviews-v2 + sidecar"]
                RV3["reviews-v3 + sidecar"]
                RT["ratings + sidecar"]
                DT["details + sidecar"]
            end
            subgraph Default["default namespace — outside the mesh (no injection label)"]
                CP["curl-plain (no sidecar)"]
            end
            subgraph MeshClient["mesh-client namespace — test client (istio.io/rev=asm-X-Y label)"]
                CM["curl-mesh + sidecar"]
            end
        end
        LB["Azure Load Balancer<br/>(public IP)"]
        LAW["Log Analytics Workspace"]
        PROM["Azure Monitor workspace<br/>(managed Prometheus)"]
        GRAF["Azure Managed Grafana"]
    end

    Internet(("Client")) -->|"http://<gateway-ip>"| LB --> GW
    GW -->|"Gateway + VirtualService (optional lessons)"| PP
    PP --> RV1 & RV2 & RV3
    RV1 & RV2 & RV3 --> RT
    PP --> DT
    CP -.->|"plaintext: reset under STRICT mTLS"| PP
    CM -.->|"mTLS: 403 by AuthorizationPolicy"| RT
    Istiod -.->|"mTLS certs + xDS config"| PP & RV1 & RV2 & RV3 & RT & DT & GW
    AKS -->|oms_agent| LAW
    AKS -->|monitor_metrics| PROM --> GRAF
```

| Layer | What's provisioned | How |
|---|---|---|
| Resource group + AKS cluster | Azure CNI Overlay, standard LB, system node pool | Terraform (`terraform/main.tf`) |
| **Istio add-on** | `istiod` control plane + optional external ingress gateway, via `service_mesh_profile { mode = "Istio" }` | Terraform |
| Observability (officially verified path) | Log Analytics, Azure Monitor managed Prometheus, Azure Managed Grafana | Terraform |
| Sample mesh app | Istio's `bookinfo` app (productpage/details/reviews v1-v3/ratings) | `deploy.sh` (`kubectl apply` from the istio/istio release matching the installed revision) |
| **Gateway lesson** | Public gateway IP plus a self-signed TLS secret (`bookinfo-gateway-cert`); no DNS or app route is configured automatically | Apply the Istio `Gateway` and `VirtualService` separately from `kubernetes-manifests/ingress/` |
| Traffic management and security | Optional, independent `DestinationRule`, `VirtualService`, `PeerAuthentication`, and `AuthorizationPolicy` examples | Apply the lesson manifests in `kubernetes-manifests/` as you reach them |

---

## Prerequisites

| Requirement | Notes |
|---|---|
| **Azure subscription** with quota for the chosen node VM size (`Standard_D4ds_v5` x 3 by default) | |
| **Azure CLI >= 2.57.0** | Required by the add-on's `az aks mesh` command group. Run `az --version`. |
| **`aks-preview` CLI extension** | Required by `deploy.sh` to verify that `az aks mesh get-revisions` is available for Istio revision discovery before Terraform runs. The script installs it if missing and stops if the command remains unavailable. It also provides optional day-2 diagnostics such as `az aks mesh get-upgrades`. |
| **Terraform >= 1.6** | Provisions the AKS cluster with the add-on enabled. |
| **kubectl** | Any recent version compatible with your target Kubernetes version. |
| **jq** | Used by `deploy.sh` (to parse Terraform outputs and pin Istio revisions) and by `terraform/scripts/default-istio-revision.sh` to discover a supported revision for a new deployment. |
| **`istioctl` (optional)** | Only needed for advanced day-2 operations such as revision-tag based canary upgrades ([Upgrade the add-on](https://learn.microsoft.com/azure/aks/istio-upgrade)) — not required for this demo. |
| **AKS cluster version >= 1.23** | Enforced by Terraform/AKS itself; `terraform.tfvars.example` defaults to a recent GA minor version. |
| No **Open Service Mesh (OSM) add-on** and no **self-managed Istio install** already on the target cluster | The Istio add-on refuses to coexist with either — see [Limitations](#limitations-of-the-aks-istio-add-on). |
| DNS zone, domain, cert-manager, or Helm | Not required. The optional ingress lesson uses the external gateway's IP over HTTP and HTTPS (self-signed certificate) and does not create DNS records. |
| **openssl** | Used by `deploy.sh` to generate the self-signed certificate for the gateway's HTTPS listener. |
| **curl** | Used by `deploy.sh` to download the official Istio Grafana dashboards, and by the walkthrough tests. |

---

## Deploying

```bash
cd AKS-Istio-Service-Mesh-Demo
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
az login
./deploy.sh
```

`deploy.sh` provisions AKS with the Istio add-on and observability stack, fetches credentials, creates a `bookinfo` namespace labeled for sidecar injection, and deploys the `bookinfo` sample app into it. The `default` namespace is intentionally left **outside** the mesh so the security lessons can call Bookinfo from there as an external/untrusted client. It does **not** apply any Gateway, VirtualService, traffic-management, or security policies: each concept is an opt-in lesson in the walkthrough below. The external gateway is enabled by default so the ingress lesson can use its public IP; `deploy.sh` also creates a self-signed TLS secret for its HTTPS listener. No DNS record or trusted certificate is configured. Set `external_ingress_gateway_enabled = false` in `terraform.tfvars` if you do not want a public gateway.

To further customize the deployment (region, node size, ingress gateway placement, a pinned Istio revision, etc.), edit `terraform/terraform.tfvars` as needed. If `istio_revisions` is empty, `deploy.sh` uses the installed revision from existing Terraform state, or discovers the supported default for a new cluster, and saves the selected revision to `terraform/terraform.tfvars` before applying. Terraform itself no longer performs live revision lookup: direct Terraform runs require a nonempty `istio_revisions` list in `terraform/terraform.tfvars`. Keep the selected revision configured after initial deployment; set it explicitly to perform a canary or other revision upgrade, and return to a single-element list after a canary rather than clearing it.

This demo does not provision Azure DNS, cert-manager, Workload Identity, or a demo-managed DNS A record. When upgrading from an older version that created a DNS record, run `./cleanup.sh` first; its legacy cleanup attempts to remove that record only when the previous Terraform state and rendered gateway IP are available. Verify the old record is gone in Azure DNS if it was important to remove. Remove obsolete DNS and Let's Encrypt entries from your existing `terraform.tfvars`.

---

## Demo walkthrough

Every manifest in `kubernetes-manifests/` demonstrates one specific Istio concept. Quick reference before diving in:

| # | Concept | Manifest(s) | What it proves |
|---|---|---|---|
| 1 | Sidecar injection | *(automatic — namespace label)* | Every pod gets an Envoy proxy transparently, no app code changes |
| 2a | Gateway listener | `ingress/gateway.yaml` | Opens HTTP (80) and HTTPS (443, self-signed) listeners on the AKS-managed external gateway; does not define an application route |
| 2b | VirtualService route | `ingress/virtualservice-productpage.yaml` | Attaches a route to the Gateway and sends `/productpage` traffic to Bookinfo |
| 3 | Mutual TLS (`STRICT`) | `security/peer-authentication-strict.yaml` | Zero-trust transport: plaintext traffic to mesh workloads is rejected |
| 4a | Deterministic routing | `traffic-management/destination-rule-reviews.yaml` + `virtualservice-all-v1.yaml` | `VirtualService`/`DestinationRule` override Kubernetes' default round-robin across all pod versions |
| 4b | Weighted canary rollout | `virtualservice-canary-v3.yaml` | Progressive delivery — shift a % of traffic to a new version without redeploying |
| 4c | Header-based routing | `virtualservice-user-routing.yaml` | Route specific users/cohorts to a specific version (dogfooding, beta rings) |
| 4d | Fault injection | `virtualservice-fault-injection.yaml` | Chaos-test downstream latency/timeout handling without touching app code |
| 5 | Identity-based authorization | `security/authorization-policy-ratings.yaml` | Zero-trust access control keyed on cryptographic workload identity (SPIFFE), not IP/network |
| 6 | Observability | `observability/*-podmonitor.yaml` + official Istio Grafana dashboards | Scrapes sidecar, ingress gateway, and istiod metrics into Azure Managed Prometheus and views them in the official Istio Mesh, Service, Workload, Control Plane, and Performance dashboards |

**Every lesson is self-contained.** Each one starts from the state `deploy.sh` leaves behind (Bookinfo running in `bookinfo`, no Gateway, routing, or security policies), lists any prerequisites in its own **Setup** block, and ends with a **Cleanup** block that returns the cluster to that starting state. Run the lessons in any order — just run each lesson's Cleanup before starting the next one. All commands are run from this demo's folder.

Bookinfo's `reviews` service has three versions, which makes routing easy to see on the page: `v1` shows **no stars**, `v2` shows **black stars** (`text-black-500`), and `v3` shows **red stars** (`text-red-500`). Only `v2` and `v3` call the `ratings` service.

### 1. Sidecar injection — the data plane

**What it demonstrates:** Istio's core mechanism — every pod in a labeled namespace gets a second container (`istio-proxy`, an Envoy proxy) injected automatically at admission time. All the concepts below work *because* this proxy transparently intercepts every request in and out of the pod.

**Setup:** none.

```bash
kubectl get pods -n aks-istio-system                  # istiod
kubectl get pods -n aks-istio-ingress                  # external ingress gateway (if enabled)
kubectl get namespace bookinfo --show-labels           # istio.io/rev=asm-X-Y enables injection
kubectl get pods -n bookinfo -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.initContainers[*].name} {.spec.containers[*].name}{"\n"}{end}'
```

**Expected result:** every `bookinfo` pod lists the app plus an injected `istio-proxy`. On Kubernetes 1.29+ revisions `istio-proxy` runs as a *native sidecar* `initContainer`, which is why the command prints both init and regular containers.

**Cleanup:** none — this lesson only reads state.

### 2. Ingress — Gateway and VirtualService, one concept at a time

**What it demonstrates:** how traffic enters the mesh. A `Gateway` and a `VirtualService` have distinct responsibilities, so this lesson applies them separately. It uses the external gateway's public IP over HTTP and HTTPS. The HTTPS listener terminates TLS with the self-signed `bookinfo-gateway-cert` secret that `deploy.sh` creates in `aks-istio-ingress`, the gateway workload namespace, so it works with browsers that default to HTTPS, but they will show a certificate warning (choose **Advanced > Proceed**). No DNS name is configured.

**Setup:** get the gateway IP.

```bash
GATEWAY_IP=$(kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "$GATEWAY_IP"
```

**2a. Gateway — define the listener.** A Gateway configures the ports, protocols, and accepted hosts for an ingress proxy. It does not decide which application receives a request:

```bash
kubectl apply -f kubernetes-manifests/ingress/gateway.yaml
curl -s -o /dev/null -w "%{http_code}\n" "http://${GATEWAY_IP}/productpage"
# -> 404
```

The request reaches the gateway, but there is no route to Bookinfo yet.

**2b. VirtualService — define the route.** The VirtualService binds to `bookinfo-gateway`, matches the Bookinfo paths, and forwards them to the `productpage` service:

```bash
kubectl apply -f kubernetes-manifests/ingress/virtualservice-productpage.yaml
curl -s -o /dev/null -w "%{http_code}\n" "http://${GATEWAY_IP}/productpage"
# -> 200
curl -sk -o /dev/null -w "%{http_code}\n" "https://${GATEWAY_IP}/productpage"   # -k accepts the self-signed cert
# -> 200
```

In a browser, open `https://<gateway-ip>/productpage` (the root path `/` is not routed and returns 404). The `*` host allows requests addressed directly to the IP, so no DNS record or `Host` override is needed.

**Cleanup:**

```bash
kubectl delete -f kubernetes-manifests/ingress/
```

### 3. Mutual TLS — zero-trust transport security

**What it demonstrates:** `security/peer-authentication-strict.yaml` puts the `bookinfo` namespace in `STRICT` mTLS mode — every connection to a Bookinfo sidecar must be mutually authenticated with certificates `istiod` issues and rotates automatically. There is no app-level TLS code anywhere in `bookinfo`. (Move the policy to `aks-istio-system` to enforce it mesh-wide instead.)

The lesson calls Bookinfo **cross-namespace** from two long-running client pods. Mesh membership is controlled with the namespace injection label (the recommended practice), not per-pod labels:

- `curl-plain` in `default` — `default` has no injection label, so this pod has no sidecar and represents a workload outside the mesh.
- `curl-mesh` in `mesh-client` — the namespace carries the same `istio.io/rev` label as `bookinfo`, so this pod gets a sidecar and the mesh identity `cluster.local/ns/mesh-client/sa/default`.

**Setup:** create the two client pods.

```bash
ISTIO_REVISION=$(kubectl get ns bookinfo -o jsonpath='{.metadata.labels.istio\.io/rev}')
kubectl create namespace mesh-client
kubectl label namespace mesh-client "istio.io/rev=${ISTIO_REVISION}"

kubectl run curl-plain -n default --image=curlimages/curl --restart=Never --command -- sleep infinity
kubectl run curl-mesh -n mesh-client --image=curlimages/curl --restart=Never --command -- sleep infinity
kubectl wait --for=condition=Ready pod/curl-plain -n default --timeout=120s
kubectl wait --for=condition=Ready pod/curl-mesh -n mesh-client --timeout=120s
```

**Baseline (before any policy):** both clients get `200` — Istio defaults to `PERMISSIVE`, which accepts plaintext and mTLS:

```bash
kubectl exec -n default curl-plain -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://productpage.bookinfo:9080/productpage
# -> 200
kubectl exec -n mesh-client curl-mesh -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://productpage.bookinfo:9080/productpage
# -> 200
```

Now apply strict mTLS and repeat:

```bash
kubectl apply -f kubernetes-manifests/security/peer-authentication-strict.yaml
kubectl exec -n default curl-plain -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://productpage.bookinfo:9080/productpage
# -> curl: (56) Recv failure: Connection reset by peer
kubectl exec -n mesh-client curl-mesh -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://productpage.bookinfo:9080/productpage
# -> 200 (its sidecar upgrades the call to mTLS)
```

**Expected result:** the plaintext client in `default` is reset by `productpage`'s sidecar, while the meshed client keeps working. Delete the policy (`kubectl delete -f kubernetes-manifests/security/peer-authentication-strict.yaml`) and `curl-plain` returns `200` again.

**Cleanup:**

```bash
kubectl delete -f kubernetes-manifests/security/peer-authentication-strict.yaml --ignore-not-found
kubectl delete pod curl-plain -n default
kubectl delete namespace mesh-client
```

### 4. Traffic management

The routing lessons (4a-4c) target the `reviews` service; fault injection (4d) targets `ratings`. Each sub-lesson's `reviews` VirtualService replaces the previous one, and each has its own cleanup.

**Setup (for all of section 4):** expose Bookinfo through the gateway and define the `reviews` subsets (`v1`, `v2`, `v3`) that every routing rule below refers to.

```bash
kubectl apply -f kubernetes-manifests/ingress/
kubectl apply -f kubernetes-manifests/traffic-management/destination-rule-reviews.yaml
GATEWAY_IP=$(kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
```

**4a. Deterministic routing (baseline).** By default, Kubernetes' `reviews` Service round-robins across *all* `v1`/`v2`/`v3` pods. First see the mix, then pin 100% of traffic to `v1` with `virtualservice-all-v1.yaml`:

```bash
# Before: a mix of no-stars (v1), text-black-500 (v2), and text-red-500 (v3)
for i in $(seq 1 12); do
  curl -s "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500' || echo "no-stars"
done | sort | uniq -c

kubectl apply -f kubernetes-manifests/traffic-management/virtualservice-all-v1.yaml

# After: 12 no-stars - every request goes to v1
for i in $(seq 1 12); do
  curl -s "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500' || echo "no-stars"
done | sort | uniq -c
```

Cleanup: `kubectl delete -f kubernetes-manifests/traffic-management/virtualservice-all-v1.yaml`

**4b. Weighted canary rollout.** Sends 90% of traffic to `v1` (stable) and 10% to `v3` (red stars) — the textbook canary-release pattern, with zero redeploys:

```bash
kubectl apply -f kubernetes-manifests/traffic-management/virtualservice-canary-v3.yaml
for i in $(seq 1 20); do
  curl -s "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500' || echo "no-stars"
done | sort | uniq -c
```

**Expected result:** roughly 18x `no-stars` (v1) vs. 2x `text-red-500` (v3) over 20 requests. Edit the weights in the manifest (e.g. 50/50), re-apply, and re-run to watch the ratio shift live.

Cleanup: `kubectl delete -f kubernetes-manifests/traffic-management/virtualservice-canary-v3.yaml`

**4c. Header-based routing.** Routes a *specific* end-user to a specific version — useful for internal dogfooding or targeted beta cohorts. User `jason` always gets `v2`; everyone else gets `v1`:

```bash
kubectl apply -f kubernetes-manifests/traffic-management/virtualservice-user-routing.yaml

COOKIE_JAR=$(mktemp)
curl -s -c "$COOKIE_JAR" -d "username=jason&password=x" "http://${GATEWAY_IP}/login" >/dev/null
curl -s -b "$COOKIE_JAR" "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500' || echo "no-stars"
# -> text-black-500 (v2) every time
curl -s "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500' || echo "no-stars"
# -> no-stars (v1) every time
```

In a browser, sign in as `jason` (any password) to see black stars; sign out to see none.

Cleanup: `kubectl delete -f kubernetes-manifests/traffic-management/virtualservice-user-routing.yaml`

**4d. Fault injection.** Injects a fixed 7s delay into calls to `ratings` for user `jason` — a chaos-engineering technique for validating that callers (timeouts, retries, user-facing error states) behave correctly under degraded dependencies, without touching any application code. The manifest creates its own `ratings` `DestinationRule` and `VirtualService`.

**Setup:** `reviews-v1` never calls `ratings`, so the delay is only visible if `jason` is routed to `v2`. Apply the header-based routing from 4c and log in as `jason`:

```bash
kubectl apply -f kubernetes-manifests/traffic-management/virtualservice-user-routing.yaml
COOKIE_JAR=$(mktemp)
curl -s -c "$COOKIE_JAR" -d "username=jason&password=x" "http://${GATEWAY_IP}/login" >/dev/null
```

Apply the fault and test:

```bash
kubectl apply -f kubernetes-manifests/traffic-management/virtualservice-fault-injection.yaml
time curl -s -b "$COOKIE_JAR" "http://${GATEWAY_IP}/productpage" | grep -o "Error fetching product reviews"
# -> Error fetching product reviews
# -> real  0m6.0xxs   (every other user is unaffected and returns immediately)
```

**Expected result:** as `jason`, the page loads after ~6s with *"Error fetching product reviews — Sorry, product reviews are currently unavailable for this book."* This is the bug fault injection is meant to uncover: `reviews` waits up to 10s for `ratings`, so it would tolerate the 7s delay, but `productpage` gives `reviews` only a 3s timeout plus 1 retry (~6s total) and gives up first.

**Variation: a delay the app *can* tolerate.** Lower the delay below `productpage`'s 3s timeout and the same request succeeds, just slower — showing the failure above is caused by the timeout mismatch, not by the delay itself:

```bash
sed 's/fixedDelay: 7s/fixedDelay: 2s/' kubernetes-manifests/traffic-management/virtualservice-fault-injection.yaml | kubectl apply -f -
time curl -s -b "$COOKIE_JAR" "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500'
# -> text-black-500 (v2 stars render)
# -> real  0m2.1xxs
```

Cleanup:

```bash
kubectl delete -f kubernetes-manifests/traffic-management/virtualservice-fault-injection.yaml
kubectl delete -f kubernetes-manifests/traffic-management/virtualservice-user-routing.yaml
```

**Cleanup (for all of section 4):** after the sub-lesson cleanups above, remove the shared setup:

```bash
kubectl delete -f kubernetes-manifests/traffic-management/ --ignore-not-found
kubectl delete -f kubernetes-manifests/ingress/
```

### 5. Authorization Policy — zero-trust identity-based access control

**What it demonstrates:** with `STRICT` mTLS in place, Istio can enforce access control based on a workload's cryptographically-verified **identity** (its Kubernetes ServiceAccount, expressed as a SPIFFE principal) rather than IP address or network segment — the essence of zero-trust. `authorization-policy-ratings.yaml` allows only the `bookinfo-reviews` ServiceAccount to call `ratings`; everything else is denied by default once any `AuthorizationPolicy` selects a workload.

**Setup:** this lesson needs strict mTLS, the two client pods from lesson 3 (see that lesson for what they represent), and the gateway for the end-to-end check.

```bash
ISTIO_REVISION=$(kubectl get ns bookinfo -o jsonpath='{.metadata.labels.istio\.io/rev}')
kubectl create namespace mesh-client
kubectl label namespace mesh-client "istio.io/rev=${ISTIO_REVISION}"
kubectl run curl-plain -n default --image=curlimages/curl --restart=Never --command -- sleep infinity
kubectl run curl-mesh -n mesh-client --image=curlimages/curl --restart=Never --command -- sleep infinity
kubectl wait --for=condition=Ready pod/curl-plain -n default --timeout=120s
kubectl wait --for=condition=Ready pod/curl-mesh -n mesh-client --timeout=120s

kubectl apply -f kubernetes-manifests/security/peer-authentication-strict.yaml
kubectl apply -f kubernetes-manifests/ingress/
GATEWAY_IP=$(kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
```

Apply the policy and test:

```bash
kubectl apply -f kubernetes-manifests/security/authorization-policy-ratings.yaml

# The meshed client is authenticated (mTLS), but its identity
# (ns/mesh-client/sa/default) is not the allowed principal -> rejected by ratings
kubectl exec -n mesh-client curl-mesh -- curl -s --max-time 5 http://ratings.bookinfo:9080/ratings/0
# -> RBAC: access denied   (HTTP 403)

# The same client can still reach productpage - the policy only selects ratings
kubectl exec -n mesh-client curl-mesh -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://productpage.bookinfo:9080/productpage
# -> 200

# The plaintext client never gets far enough to be authorized - mTLS rejects it first
kubectl exec -n default curl-plain -- curl -sS --max-time 5 -o /dev/null -w "%{http_code}\n" http://ratings.bookinfo:9080/ratings/0
# -> curl: (56) Recv failure: Connection reset by peer
```

**End-to-end check:** the app still works, because `reviews` (the allowed identity) calls `ratings` on the user's behalf. With no `reviews` routing applied, requests round-robin across `v1`/`v2`/`v3`, so star ratings from `v2`/`v3` still render:

```bash
for i in $(seq 1 12); do
  curl -s "http://${GATEWAY_IP}/productpage" | grep -o -m1 'text-\(black\|red\)-500\|Ratings service is currently unavailable' || echo "no-stars"
done | sort | uniq -c
# -> a mix of no-stars, text-black-500, and text-red-500
```

If `reviews` were blocked from `ratings`, the output would show *"Ratings service is currently unavailable"* instead of `text-black-500`/`text-red-500`.

**Cleanup:**

```bash
kubectl delete -f kubernetes-manifests/security/
kubectl delete -f kubernetes-manifests/ingress/
kubectl delete pod curl-plain -n default
kubectl delete namespace mesh-client
```

### 6. Observability — Azure Managed Prometheus + official Istio dashboards

**What it demonstrates:** Istio proxies emit request and latency metrics without application instrumentation. Terraform provisions an Azure Monitor workspace for managed Prometheus, Azure Managed Grafana, the workspace integration, and the Grafana managed identity's `Monitoring Data Reader` role. The integration automatically adds the Prometheus data source to Grafana.

When monitoring is enabled, Azure Monitor installs its `azmonitoring.coreos.com/v1` PodMonitor CRD. `deploy.sh` waits for that CRD and applies two manifests from `kubernetes-manifests/observability/`. They use Azure Monitor's managed PodMonitor API group, not the upstream Prometheus Operator group.

| Manifest | Scrapes | Feeds |
|---|---|---|
| `istio-bookinfo-podmonitor.yaml` | Bookinfo sidecars (`http-envoy-prom`): `istio_*` and `envoy_cluster_upstream_cx_active` | Mesh, Service, Workload, Performance |
| `istio-control-plane-podmonitor.yaml` | istiod in `aks-istio-system` (port `http-monitoring`, labelled `app="istiod"`) and the external ingress gateway | Control Plane, Performance, ingress traffic in Mesh/Service/Workload |

> **mTLS limitation:** Microsoft currently documents Istio metrics collection with Azure Managed Prometheus as unsupported when Istio mutual TLS is enabled. Make sure the `PeerAuthentication` from lessons 3/5 has been removed (their Cleanup blocks do this).

**Setup:** expose Bookinfo through the gateway and generate some traffic for the dashboards.

```bash
kubectl apply -f kubernetes-manifests/ingress/
GATEWAY_IP=$(kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
for i in $(seq 1 200); do curl -s -o /dev/null "http://${GATEWAY_IP}/productpage"; done
```

`deploy.sh` has already imported the official Istio dashboards from grafana.com. These are the same dashboards that self-hosted Istio installs with `samples/addons/grafana.yaml`. Terraform grants you the `Grafana Admin` role so the script can import them, and each one gets a fixed uid so re-running `deploy.sh` overwrites it instead of creating a duplicate.

| Dashboard | grafana.com ID | URL path | What to look at |
|---|---|---|---|
| Istio Mesh | [7639](https://grafana.com/grafana/dashboards/7639) | `/d/istio-mesh` | Global request volume, success rate, 4xx/5xx, per-service table |
| Istio Service | [7636](https://grafana.com/grafana/dashboards/7636) | `/d/istio-service` | Pick `productpage.bookinfo.svc.cluster.local`: client/server request rate, latency, inbound workloads |
| Istio Workload | [7630](https://grafana.com/grafana/dashboards/7630) | `/d/istio-workload` | Pick namespace `bookinfo` and a workload such as `reviews-v3`: inbound and outbound traffic |
| Istio Control Plane | [7645](https://grafana.com/grafana/dashboards/7645) | `/d/istio-control-plane` | istiod version, XDS connections and pushes, sidecar injections, istiod CPU/memory |
| Istio Performance | [11829](https://grafana.com/grafana/dashboards/11829) | `/d/istio-performance` | Sidecar and istiod CPU/memory |

Open the Mesh dashboard:

```bash
echo "$(terraform -chdir=terraform output -raw grafana_endpoint)/d/istio-mesh"
```

Metrics take 1–2 minutes to appear after the traffic loop. Try running lesson 4b (canary) or 4d (fault injection) while the Mesh and Service dashboards are open to see the request split and the errors.

> **AKS differences:** these dashboards target self-hosted Istio, so a few panels stay empty on the add-on. The Performance dashboard's ingress gateway panels look for pods named `istio-ingressgateway-*`, while AKS names them `aks-istio-ingressgateway-external-*`. Panels that use `container_fs_usage_bytes` are empty because Azure Managed Prometheus doesn't collect that cAdvisor metric by default.

**Cleanup:** the PodMonitors and the imported dashboards are part of the base deployment and can stay. Remove the gateway resources:

```bash
kubectl delete -f kubernetes-manifests/ingress/
```

For official background, see [Collect Istio metrics with Managed Prometheus](https://learn.microsoft.com/azure/azure-monitor/containers/prometheus-istio-integration) and [Connect an Azure Monitor workspace to Azure Managed Grafana](https://learn.microsoft.com/azure/managed-grafana/how-to-connect-azure-monitor-workspace).

**Kiali and Jaeger/distributed tracing are *not* part of the managed add-on** — they're optional, self-managed OSS components you install yourself with Helm, pointed at the add-on's control plane namespace (`aks-istio-system` instead of the upstream default of `istio-system`). Treat this as an advanced follow-up exercise; see [Kiali's Helm install docs](https://kiali.io/docs/installation/installation-guide/) and the [Istio addons](https://github.com/istio/istio/tree/master/samples/addons) sample manifests as starting points.

---

## Limitations of the AKS Istio add-on

Straight from [Microsoft's documented limitations](https://learn.microsoft.com/azure/aks/istio-about#limitations) — know these before you commit to the add-on for a production mesh:

- **No coexistence** with the Open Service Mesh (OSM) add-on or a self-managed/manual Istio install on the same cluster.
- **No virtual nodes** (ACI-backed pods) in the mesh.
- **No Ambient mode** (sidecar-less data plane) yet — Microsoft is contributing upstream, but there's no add-on integration timeline.
- **No multi-cluster mesh** — single-cluster only.
- **No Windows Server containers** in the mesh (upstream Istio itself doesn't support this yet either).
- **Blocked custom resources**: `ProxyConfig`, `WorkloadEntry`, `WorkloadGroup`, `IstioOperator`, `WasmPlugin` cannot be used to customize the add-on.
- **`EnvoyFilter` is allowed but unsupported** — issues caused by a custom `EnvoyFilter` (e.g. a broken Lua script) are outside Microsoft's support scope.
- **No Gateway API / GAMMA support** for mesh traffic management via this add-on (that's the separate App Routing Istio Gateway API feature, ingress-only).
- Only a **subset of `MeshConfig`** fields can be customized; others are unsupported or entirely blocked.
- **No automatic upgrades** — an out-of-date Istio revision is *not* upgraded when the AKS cluster auto-upgrades, and can eventually block the cluster's own auto-upgrade. You must run `az aks mesh upgrade` yourself.
- Only **one internal and one external ingress gateway** are allowed per cluster.
- Ingress/egress gateway **port/protocol customization is not supported** (only annotations and `externalTrafficPolicy`).
- Istio versions are pinned to Microsoft-tested **revisions** (`asm-X-Y`) on a support calendar — you don't get upstream Istio releases the day they ship.

---

## When to choose which

| | **App Routing (Istio) add-on**<br/>[`AKS-Istio-Gateway-API`](../AKS-Istio-Gateway-API/README.md) | **Istio service mesh add-on**<br/>(this demo) | **Self-managed OSS Istio** |
|---|---|---|---|
| Scope | Ingress only | Full mesh: north-south + east-west | Full mesh, fully customizable |
| Sidecars | None | Injected cluster-wide | Injected cluster-wide (or Ambient) |
| Support | Microsoft | Microsoft (within documented limits) | Self-supported / community |
| Upgrade ownership | Microsoft-managed | You trigger it; Microsoft ships tested revisions | Entirely yours, any cadence |
| Customization ceiling | Low | Medium (blocked CRDs, subset of `MeshConfig`) | Full Istio API surface |
| Multi-cluster / Ambient / Gateway API for mesh traffic | N/A | ❌ Not supported | ✅ Supported |
| Operational effort | Minimal | Low-medium | High (you own istiod scaling, CA rotation, CVE patching, CRD lifecycle) |

**Choose the AKS Istio service mesh add-on (this demo) when:**
- You need real mesh features — mTLS everywhere, fine-grained `AuthorizationPolicy`, canary/weighted routing, retries/circuit breaking — on a **single AKS cluster**.
- You want Microsoft to own `istiod` scaling, verified compatibility with your AKS version, and official support, and you can live with the add-on's blocked customizations.
- Your observability needs are satisfied by **Azure Monitor managed Prometheus + Azure Managed Grafana** (the officially verified path), and Kiali/Jaeger (if wanted) can be self-installed as a side project.
- You're fine following Microsoft's Istio revision support calendar rather than tracking every upstream Istio release the day it lands.

**Choose self-managed OSS Istio when:**
- You need **Ambient mode**, **multi-cluster/multi-network mesh**, or Istio's **Gateway API (GAMMA)** support for mesh traffic — none of which the add-on offers today.
- You need to customize `ProxyConfig`, `WorkloadEntry`, `WorkloadGroup`, `IstioOperator`, or `WasmPlugin`, or need full `MeshConfig` control.
- You need the latest upstream Istio minor/patch release immediately, not gated by AKS's revision support calendar.
- You're running a consistent mesh across non-AKS or multi-cloud/hybrid clusters and want one Istio version/toolchain everywhere.
- You're prepared to own istiod scaling, CA/certificate rotation, CVE patching, and CRD lifecycle yourself (or via a vendor other than Microsoft, e.g. Istio-in-a-box distros).

**Choose the App Routing (Istio) add-on instead of both when:** all you need is modern L7 ingress (Gateway API, TLS termination, header/path routing) with **no mesh, no sidecars, and minimal operational surface** — see the [AKS-Istio-Gateway-API](../AKS-Istio-Gateway-API/README.md) demo.

---

## Upgrading the add-on (day 2)

The add-on uses [canary minor-revision upgrades](https://learn.microsoft.com/azure/aks/istio-upgrade): the new revision's control plane runs alongside the existing one, you manually roll data-plane workloads over (relabel namespace + restart pods), verify health, then complete or roll back. In Terraform terms this maps to setting `istio_revisions = ["asm-X-Y", "asm-X-Z"]` (both revisions) during the canary window, then back down to a single-element list once you commit. Patch versions (proxy/istiod image patches within the same revision) roll out automatically via AKS releases; you still restart workloads yourself to pick up the patched sidecar image.

## Cleanup

```bash
./cleanup.sh
```

Prompts for confirmation, uses the installed Istio revision recorded in Terraform state (or the configured revision as a fallback) for `terraform destroy`, so teardown does not depend on a live Azure compatibility lookup. It then removes local state files and the `.terraform` provider cache, and removes the cluster's context/cluster/user entries from your local `~/.kube/config`. If no revision is available from state or configuration, cleanup stops and asks you to set the installed revision in `terraform.tfvars`. For state created by an older version, cleanup attempts to remove the legacy demo A record when its Terraform outputs and rendered gateway IP are available; verify its removal in Azure DNS if needed. Current deployments do not create or manage DNS records.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Pods stuck with 1/1 containers instead of 2/2 | Namespace isn't labeled with `istio.io/rev=<revision>` (the generic `istio-injection=enabled` label does **not** work for the add-on), or the pod was created before the label was applied — restart the deployment. |
| `403 RBAC: access denied` on requests that should be allowed | Check the `AuthorizationPolicy` `selector` and `principals` match the caller's actual ServiceAccount (`kubectl get pod <pod> -o jsonpath='{.spec.serviceAccountName}'`). |
| `terraform apply`/`plan` fails with `No Istio add-on revision compatible with Kubernetes ...` | No supported Istio revision for your `location`/`kubernetes_version` combo. Run `az aks mesh get-revisions --location <region> -o table` (requires `aks-preview`) and either adjust `kubernetes_version` or pin a supported `istio_revisions` value in `terraform.tfvars`. |
| Ingress gateway has no external IP | Confirm `external_ingress_gateway_enabled = true`; Standard Load Balancer provisioning can take a few minutes. Check `kubectl get svc aks-istio-ingressgateway-external -n aks-istio-ingress -w`. |
| Gateway IP responds but Bookinfo does not load | Apply the Gateway first, then the VirtualService; check `kubectl get gateway,virtualservice -n bookinfo` and verify the external gateway selector in `ingress/gateway.yaml`. |
