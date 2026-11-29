# AKS Flux Extension Demo

Configure AKS with the managed Flux extension and demonstrate GitOps reconciliation with Terraform.

## Overview

Terraform creates a small AKS cluster, installs the Azure-managed `microsoft.flux`
extension, and connects it to your external public application repository.
An optional Podinfo sample is included under [gitops](gitops). Git is the workload source of truth:
changes are pulled into AKS, and manual changes are corrected automatically.

See [Architecture](#architecture) for the diagram, resource ownership, networking,
and security trade-offs. No Azure resources are created until you run deployment.

## Blog Series: One Cluster, Independent Lessons

The foundation article,
[Getting started with the AKS Flux extension](https://kasunrajapakse.me/blog/flux-gitops-aks-extension-getting-started/),
uses `cluster-config` and the optional Podinfo sample. The Kustomize manifests now
live at `gitops/kustomize`; update older examples to use that path.
The Helm and image automation lessons add their own configurations; neither
replaces the first lesson.

| Layer or lesson | Files | Azure configuration / source namespace | Application namespace |
| --- | --- | --- | --- |
| Shared foundation | [terraform/main.tf](terraform/main.tf) | Managed extension in `flux-system` | Shared AKS cluster |
| Git + Kustomize | [terraform/kustomize-demo.tf](terraform/kustomize-demo.tf), [gitops/kustomize/apps](gitops/kustomize/apps), [gitops/kustomize/infra](gitops/kustomize/infra) | `cluster-config` | `flux-demo` |
| Helm chart in Git | [terraform/helm-demo.tf](terraform/helm-demo.tf), [gitops/helm](gitops/helm) | `helm-demo-config` | `kubeplay-helm` |
| Image automation | [terraform/image-automation-demo.tf](terraform/image-automation-demo.tf), [gitops/image-automation](gitops/image-automation) | `image-demo-config` | `flux-image-demo` |

### Setup Once

1. Follow [Configure And Deploy](#2-configure-and-deploy) with the example
   Terraform variables. Use `bash deploy.sh --demo kustomize` for the foundation article.
2. Verify Podinfo reconciliation using [the bundled sample](#use-the-bundled-sample).
3. Keep the same Terraform directory, state, AKS cluster, and managed extension
   for subsequent lessons. Terraform loads all `.tf` files in this directory;
   splitting the files does not create separate infrastructure stacks.

The application namespace and deployment permissions are prerequisites, not the
Helm lesson itself. [gitops/helm/prerequisites](gitops/helm/prerequisites) contains
the namespace, service account, Role, and RoleBinding. Its parent Kustomize
definition includes them automatically, so there is no separate manual RBAC step.
Explain this Azure-managed Flux impersonation requirement once; the Helm lesson
can then concentrate on its source and release.

### Demonstrate One Concept At A Time

- **Kustomize:** change Podinfo's replica override or UI message in
  [gitops/kustomize/apps](gitops/kustomize/apps), publish the change, and observe `cluster-config-apps`.
- **Helm:** run `bash deploy.sh --demo helm`, then follow
  [Deploy A Helm Chart From Another Repository](#deploy-a-helm-chart-from-another-repository).
  Focus on [gitrepository.yaml](gitops/helm/gitrepository.yaml) and
  [helmrelease.yaml](gitops/helm/helmrelease.yaml), change `ui.title`, publish,
  and observe the release revision.
- **Image automation:** run `bash deploy.sh --demo image-automation`, then follow
  [Automate Image Updates](#automate-image-updates). Watch Flux select an image,
  commit the marked field to a bot branch, and roll out the change after review
  and merge.

All demos reconcile independently and appear as separate Azure portal entries.
The Helm lesson currently teaches **a chart stored in Git**, not a published HTTP
`HelmRepository`. Keep a future Helm repository, Blob, or OCI lesson in its own
GitOps directory, Azure configuration, configuration namespace, and application
namespace. Give each its own prerequisites; do not share an application namespace
or let two configurations reconcile the same objects.

### Remove A Lesson, Not The Shared Cluster

To deliberately remove the Helm lesson while retaining Kustomize, first remove
`helmrelease.yaml` from the resources in `gitops/helm/kustomization.yaml` and publish
the change. Keep the GitRepository and `prerequisites` deployed while the release
uninstalls:

```bash
kubectl wait --for=delete helmrelease/helm-demo-kubeplay -n kubeplay-helm --timeout=600s
```

After that succeeds, export the subscription ID and remove the Helm configuration:

```bash
export ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
terraform -chdir=terraform plan -var='enabled_demos=["kustomize"]'
terraform -chdir=terraform apply -var='enabled_demos=["kustomize"]'
```

Review the plan to confirm only the Helm configuration is being removed. For direct
Terraform commands below, export `ARM_SUBSCRIPTION_ID` in the same shell first.
To remove Kustomize instead, use `enabled_demos=["helm"]`; an empty list removes
all configurations but retains the cluster and extension. Include
`"image-automation"` in the list if you want to retain that lesson too.
Pruning removes the Helm resources and `kubeplay-helm` namespace, including its
demo data; confirm the uninstall and check for retained volumes afterward.
The Kustomize foundation and managed extension remain.

Do **not** use [cleanup.sh](cleanup.sh) between lessons: it destroys the whole
cluster, including any additional Flux demos you have installed. Reserve it for
the end of the series. Do not remove individual Terraform files to disable demos.

## Architecture

The demo separates infrastructure ownership (Terraform) from continuous workload
delivery (Flux). A Git push does not require inbound access from GitHub to AKS.

```mermaid
flowchart TB
    Developer[Developer] -->|Commit and merge manifests| Git[External public application repository]
    Operator[Operator running Terraform] -->|Azure API| ARM[Azure Resource Manager]
    ARM --> RG[Demo resource group]
    RG --> AKS[AKS with managed identity]
    RG --> Extension[microsoft.flux extension]
    RG --> Config[cluster-config Flux configuration]
    AKS --> Nodes[Named node resource group: VMs, disks, networking]
    Extension --> Controllers
    Config -->|Source and Kustomization definitions| Agent

    subgraph Cluster[Inside AKS]
        subgraph Controllers[flux-system namespace]
            Agent[Azure Flux configuration agent and controller]
            Source[source-controller]
            Kustomize[kustomize-controller]
            Other[helm-controller and notification-controller]
        end
        subgraph Objects[cluster-config namespace]
            Repo[GitRepository]
            Apps[apps Flux Kustomization]
        end
        subgraph Workload[Application namespaces defined by external repository]
            Resources[Application resources]
        end
    end

    Agent --> Objects
    Repo --> Source
    Source -->|Outbound HTTPS pull every 60 seconds| Git
    Source -->|Fetched source artifact| Kustomize
    Apps --> Kustomize
    Kustomize -->|Apply, reconcile and prune selected Git path| Resources
    Agent -->|Compliance and object status| ARM
```

### Reconciliation Sequence

1. Terraform creates the resource group and managed-identity AKS cluster.
2. Terraform installs the managed `microsoft.flux` extension on the Stable train.
   No version is pinned, allowing Azure's extension auto-upgrade behavior.
3. Terraform creates the selected demo configurations after the extension. Azure's agents create
   the GitRepository and Flux Kustomization custom resources.
4. The source controller polls the public Git repository over HTTPS every 60 seconds.
5. The `apps` Kustomization reconciles the exact directory selected by `gitops_path`.
   An optional separate Azure Flux configuration, `helm-demo-config`, reconciles
   `gitops_helm_path` through its own `helm` Kustomization.
   The image lesson similarly uses `image-demo-config`, `gitops_image_path`
   and the `images` Kustomization.
   Namespaces and prerequisites must be included in that configuration or already
   exist. This demo does not require an `infra/apps` layout in the external repo.
6. Failed reconciliation retries every 30 seconds; the basic Kustomization has a
   five-minute timeout and the optional Helm path has a ten-minute timeout.
   The deployment script displays status without assuming
   a particular application or waiting for its rollout.
7. Flux regularly corrects drift and prunes resources removed from the source.
   Controllers and Azure agents report their status independently of Terraform.

Any `kustomization.yaml` in your external repository is a Kustomize build definition,
not a Flux `Kustomization` custom resource. Azure generates the Flux resource from
the Terraform configuration, including source path, interval and pruning settings.
See [Is Flux Bootstrap Needed?](#is-flux-bootstrap-needed) for how this differs
from self-managed Flux installation.

### Ownership

| Owner | Resources |
| --- | --- |
| Terraform | Resource group, AKS, Flux extension, independent Azure Flux configurations. |
| AKS | Node resource group, node VMs, disks and cluster networking. |
| Managed extension | Flux controllers and Azure configuration agents in `flux-system`. |
| Azure configuration agents | Managed GitRepository and Flux Kustomizations in each selected configuration namespace. |
| External application Git repository and Flux | Resources declared at the selected Git path. |
| Operator | Image lesson Git write Secret in `image-demo-config`, outside Git and Terraform state. |

Terraform's explicit dependency ensures the configuration is destroyed before
the extension. The cluster is destroyed only after its configuration and extension.
Terraform does not apply application manifests directly. Flux deploys either the
bundled sample or resources from your external repo. Your external repo
can provision resources with their own cleanup requirements, including Helm
releases, public load balancers and retained persistent disks. Review those
lifecycles separately; do not assume deleting this demo removes retained resources
outside its resource groups.

### Networking

- Azure CNI Overlay with Cilium provides pod networking and policy capability.
  This demo does not define application NetworkPolicies or a custom VNet.
- The Kubernetes API is public for simple local administration. The demo uses
  local kubeconfig authentication with Kubernetes RBAC enabled, not Entra ID login.
- Git access is outbound HTTPS: no webhook receiver or inbound GitHub connection
  is required. GitHub supplies manifests; application images come from the
  registries referenced by your external repository.
- Azure agents need outbound HTTPS to `management.azure.com`,
  `<region>.dp.kubernetesconfiguration.azure.com`, `login.microsoftonline.com`, and
  `mcr.microsoft.com`, plus normal AKS outbound dependencies. Restricting egress
  requires allowing these documented service endpoints and image-layer endpoints.
- Application exposure, ingress, DNS, certificates and NetworkPolicies are
  determined by your external manifests, not by this infrastructure demo.

### Demo Decisions And Production Changes

This uses a conventional AKS cluster with a fixed node pool instead of AKS
Automatic so node count, resource names and Terraform ownership are explicit for
the tutorial. The Free control-plane tier, two shared system/workload nodes,
public API, and local authentication keep the example small; this is not a
production landing zone or a highly available reference architecture.

The AKS control plane uses a system-assigned managed identity. The public Git
source needs no Git credentials. Cluster-scoped reconciliation supports resources
across namespaces but grants powerful cluster-wide permissions: only trusted
contributors should be able to modify the tracked source. Apply workload security
controls, probes and resource limits in your application repository. The optional
Podinfo sample includes non-root execution, a read-only root filesystem, resource
limits, probes, and a namespace enforcing restricted Pod Security. Image automation
is disabled unless selected with `--demo image-automation` or `--demo all`.
That lesson proposes image-version commits on a separate branch; deployment still
requires review and merge into the reconciled branch.

For production, evaluate a private/restricted API endpoint, Entra ID and Azure
RBAC with local accounts disabled, namespace-scoped tenant configurations,
authenticated private Git sources, protected branches, pinned image digests,
dedicated workload pools, zones, autoscaling and disruption budgets. Add Azure
Monitor/managed Prometheus, upgrade/maintenance policies, NetworkPolicies and a
secured remote Terraform backend. None of those services are silently provisioned
by this focused demo. Local state and kubeconfig remain sensitive even though they
are gitignored.

## Files

```text
AKS-Flux-Extension/
  README.md
  deploy.sh
  cleanup.sh
  gitops/
    kustomize/
      kustomization.yaml
      infra/
        kustomization.yaml
        namespace.yaml
      apps/
        kustomization.yaml
        deployment.yaml
        service.yaml
    helm/
      kustomization.yaml
      gitrepository.yaml
      helmrelease.yaml
      prerequisites/
        kustomization.yaml
        namespace.yaml
        rbac.yaml
    image-automation/
      kustomization.yaml
      namespace.yaml
      apps/
        kustomization.yaml
      gitrepository.yaml
      imagepolicy.yaml
      imageupdateautomation.yaml
  terraform/
    versions.tf
    variables.tf
    main.tf
    kustomize-demo.tf
    helm-demo.tf
    image-automation-demo.tf
    outputs.tf
    terraform.tfvars.example
```

## Prerequisites

- Azure CLI, Terraform >= 1.7, kubectl, Git, and jq for cleanup.
- An Azure subscription with permission to create resource groups, AKS, and
  `Microsoft.KubernetesConfiguration/extensions` and `fluxConfigurations` resources.
  Provider registration also requires subscription-level permission; ask an
  administrator to register the providers if necessary.
- Enough regional VM quota for two `Standard_D2s_v6` nodes (four vCPUs, plus upgrade
  headroom). Change the size or region if unavailable.
- A **public application repository and published branch containing Kubernetes
  manifests or a Kustomize configuration** at the path you select.
- Outbound HTTPS to GitHub, your application's image registries, Microsoft
  Container Registry and the Azure
  endpoints described in [Networking](#networking).

This is a new-cluster demo, not an installer for an existing cluster. It does not
install self-managed Flux with `flux bootstrap`; Azure manages the extension.

## Is Flux Bootstrap Needed?

**No `flux bootstrap` command is needed with this AKS extension setup.**

In a typical self-managed OSS setup, `flux bootstrap` installs Flux controllers,
writes their manifests and sync configuration to Git, and connects the cluster to
that repository. It is a convenient workflow, not the only way to install OSS Flux.

Here, Terraform creates two Azure resources instead:

1. `azurerm_kubernetes_cluster_extension` installs the managed Flux controllers.
2. `azurerm_kubernetes_flux_configuration` tells Azure's agents to create the
  GitRepository and Flux Kustomization resources for your repository and path.

The extension alone does not select an application repository. Both resources
are needed in this demo. Azure does not commit bootstrap manifests to your Git
repository, and you should not bootstrap a second Flux installation over the
managed extension.

## 1. Prepare Your Application Repository

Choose an existing public GitHub repository and a published branch. Set
`gitops_path` to the exact directory Flux should reconcile, for example `./apps`,
`./clusters/demo`, or `./` if the repository root contains only deployable content.
The directory should contain Kubernetes YAML or a `kustomization.yaml` referencing
the application resources. A Helm chart alone is not sufficient: use appropriate
Flux HelmRepository/HelmRelease resources if your application is Helm-based.

Include any required Namespace manifests and application prerequisites in the
selected configuration, or ensure they already exist. For external applications,
the demo does not assume a namespace or an `infra/apps` directory layout. Avoid
pointing Flux at a broad directory containing unrelated or non-Kubernetes YAML.

Flux cannot read uncommitted files or a branch that only exists locally.
Keep local Terraform settings and state out of Git.

### Use The Bundled Sample

The optional [gitops/kustomize](gitops/kustomize) directory contains a Podinfo Deployment with a
Kustomize override setting three replicas,
a ClusterIP Service on port 9898, and the `flux-demo` namespace. Its root
[kustomization.yaml](gitops/kustomize/kustomization.yaml) includes both `infra` and `apps`,
so they are reconciled by the `apps` Flux Kustomization. KubePlay is separate and
is enabled with `bash deploy.sh --demo helm`, as described below.

Publish these files to your public repository and branch first. To use a fork of
this repository, set these values in your ignored Terraform variables file:

```hcl
git_repository_url = "https://github.com/YOUR-ACCOUNT/Code-Snippets.git"
git_branch         = "main"
gitops_path        = "./AKS-Flux-Extension/gitops/kustomize"
```

Alternatively, place the entire `gitops` directory in your separate application
repository and set `gitops_path = "./gitops/kustomize"`. Select the demo directory, not only
`gitops/kustomize/apps`, so Flux also creates the namespace. Do not select `gitops`
itself: each demo has its own entry point and there is no shared root Kustomization.
Use your published feature branch
in `git_branch` if the files are not yet available on `main`.

After deployment, with the AKS context selected:

```bash
kubectl wait --for=create deployment/podinfo -n flux-demo --timeout=600s
kubectl rollout status deployment/podinfo -n flux-demo --timeout=300s
kubectl port-forward -n flux-demo service/podinfo 9898:9898
```

Open <http://localhost:9898> while the port-forward is running. For the Git-change
and drift walkthroughs below, use `APP_NAMESPACE="flux-demo"` and
`APP_DEPLOYMENT="podinfo"`. Change `replicas[].count` in
[gitops/kustomize/apps/kustomization.yaml](gitops/kustomize/apps/kustomization.yaml) to adjust the replica
count; this overrides `spec.replicas` in the Deployment manifest. Change
`PODINFO_UI_MESSAGE` in [gitops/kustomize/apps/deployment.yaml](gitops/kustomize/apps/deployment.yaml)
to update the message. Publish changes to the configured Git source. No public
application endpoint is created by this sample.

#### Example Browser Output

Opening <http://localhost:9898/> in a browser displays the Podinfo UI with the
configured message, serving pod name, version, and Ping button:

![Podinfo UI showing Hello from AKS Flux GitOps](podinfo-output.png)

Podinfo serves HTML to browser User-Agent headers and JSON to ordinary CLI requests.
The UI loads Vue and Vuetify from `cdn.jsdelivr.net`. If Brave Shields or another
script blocker produces a blank page, allow those scripts for this localhost site
or disable Shields for this site only, then reload. This is a browser issue, not a
Flux or Kubernetes connectivity failure.

#### Example CLI Output

Keep the port-forward running and use a second terminal:

```bash
curl --fail --silent --show-error http://localhost:9898/ | jq
```

Example response from the same application:

```json
{
  "hostname": "podinfo-6d884f55cc-l8s5p",
  "version": "6.7.1",
  "revision": "6b7aab8a10d6ee8b895b0a5048f4ab0966ed29ff",
  "color": "#34577c",
  "logo": "https://raw.githubusercontent.com/stefanprodan/podinfo/gh-pages/cuddle_clap.gif",
  "message": "Hello from AKS Flux GitOps",
  "goos": "linux",
  "goarch": "amd64",
  "runtime": "go1.23.2",
  "num_goroutine": "6",
  "num_cpu": "4"
}
```

The hostname and runtime fields vary by pod and node; version and revision vary
with the deployed image. To request the HTML response from the CLI instead:

```bash
curl --fail --silent --show-error --user-agent 'Mozilla/5.0' http://localhost:9898/
```

### Automate Image Updates

This lesson runs [KubePlay](https://github.com/kasunsjc/k8s-demo-sample-app) with
its four public Docker Hub images: `kasunsjc/kubeplay-inspector-api`,
`kasunsjc/kubeplay-notes-api`, `kasunsjc/kubeplay-worker`, and
`kasunsjc/kubeplay-ui-gateway`. Redis is included as the application's datastore,
but its image is not automated.

This lesson reuses the existing Terraform state, resource group, AKS cluster and
`microsoft.flux` extension. The deploy script adds to existing selections, so
running it after Kustomize or Helm retains those lessons. `--demo all` includes
image automation and therefore also needs the Git write credential described here.

Terraform enables the managed `image-reflector-controller` and
`image-automation-controller` only while this lesson is selected, using
[Microsoft's extension settings](https://learn.microsoft.com/en-us/azure/azure-arc/kubernetes/tutorial-use-gitops-flux2#deploy-the-flux-extension-with-extra-parameters).
Do not install a second Flux instance.

#### Configure The Source And Write Credential

1. Publish [gitops/image-automation](gitops/image-automation) to your own public
   repository on the branch already configured by `git_branch`.
2. Keep the same ignored Terraform variables file. Defaults work for a fork of
   this repository; override these values only if needed:

   ```hcl
   gitops_image_path     = "./AKS-Flux-Extension/gitops/image-automation"
   image_push_branch     = "feature/flux-image-updates"
   image_git_secret_name = "image-demo-git-auth"
   ```

   `git_repository_url` and `git_branch` are shared with the other lessons.
   Terraform's post-build substitution injects those values, the bot branch,
   update directory and Secret name into the GitOps resources. You do not need
   to hard-code your repository URL in the YAML. Select a narrow, non-root
   `gitops_image_path`; the bot only updates marked YAML fields under that path.
   The bot branch must differ from `git_branch` and must be a dedicated
   `feature/...` branch. Do not use a developer's existing branch: Flux can
   replace the bot branch's history when refreshing its proposal.
3. On a fresh setup, run `bash deploy.sh --demo setup` first to provision the
   shared cluster and select its kubectl context. Skip this if already deployed.
4. Create a fine-grained GitHub token for **only your demo repository**, with
   **Contents: Read and write**. Keep branch protection on the reconciled branch.
   Flux does not create a PR, so the token does not need PR permissions.
   Use a dedicated automation identity in real environments.
5. Store the Git username and token in files **outside the repository**, with
   owner-only permissions. The files must contain only the respective value.
   Use your password manager or secure editor; do not paste tokens into command
   arguments, shell history, Terraform variables, or Git manifests.

   ```bash
   kubectl create namespace image-demo-config --dry-run=client -o yaml | kubectl apply -f -
   kubectl create secret generic image-demo-git-auth -n image-demo-config \
     --from-file=username=/secure/path/git-username \
     --from-file=password=/secure/path/git-token \
     --dry-run=client -o yaml | kubectl apply -f -
   ```

   Match the Secret name to `image_git_secret_name` if overridden. The Secret is
   an operator-managed prerequisite in `image-demo-config`; it is not tracked by
   Git or stored in Terraform state. Remove temporary credential files securely
   when no longer needed, and revoke the token when finishing the lesson.
6. Deploy the new lesson:

   ```bash
   bash deploy.sh --demo image-automation
   ```

   Terraform options are forwarded as before; for example:

   ```bash
   bash deploy.sh --demo image-automation \
     -var='image_push_branch=feature/kubeplay-updates'
   ```

   Persist overrides in the ignored variables file for subsequent deploys.
   The script waits for both controller Deployments, then displays resource
   status. That is not proof of a successful Git push; verify the conditions below.

#### Follow The Automation Loop

The new Azure portal GitOps entry is `image-demo-config`, with Flux Kustomization
`image-demo-config-images`. Its public Azure-managed source reads the reconciled
branch without credentials. A **separate**, Git-owned
[GitRepository](gitops/image-automation/gitrepository.yaml), `image-demo-writer`,
uses the write Secret; do not patch the Azure-managed source.

The local [apps/kustomization.yaml](gitops/image-automation/apps/kustomization.yaml)
references the application's upstream Kustomize base at a pinned Git commit.
It keeps the existing probes, service wiring, ConfigMaps, demo Secrets, worker
CronJob, Redis StatefulSet and NetworkPolicies. Local overrides isolate the app
in `flux-image-demo`, use the AKS `managed-csi` storage class, and remove the
upstream namespace and Ingress. The parent still creates the restricted
`flux-image-demo` namespace. No ingress controller or public endpoint is needed.
Flux needs outbound GitHub access to fetch this remote base during builds; keep
remote-base fetching enabled in the Kustomize controller.

1. Four [ImageRepository objects](gitops/image-automation/imagepolicy.yaml) scan
   the public Docker Hub repositories every minute. No ACR is provisioned.
   Anonymous registry access is sufficient for this demo; Docker Hub pull and
   API rate limits still apply.
2. Each ImagePolicy selects the highest stable tag matching `>=0.1.2 <0.2.0`.
   All four local `newTag` overrides start at `0.1.1`, so the published `0.1.2`
   images can demonstrate an update without building or publishing new images.
   `latest`, short aliases such as `0.1`, and `sha-*` tags are not selected.
3. [ImageUpdateAutomation](gitops/image-automation/imageupdateautomation.yaml)
   checks out `git_branch` and updates the four marked `newTag` fields in the
   local app Kustomization. For example,
   `{"$imagepolicy": "image-demo-config:notes-api:tag"}` updates only the Notes API
   tag, not its repository name. It commits to `image_push_branch` every minute
   when updates are needed; the pinned upstream app repository is never modified.
4. Review and merge the bot's change. Flux then reads the merged commit and
   reconciles the four Deployments and the worker CronJob in `flux-image-demo`.
   Kustomize's worker image override applies to both the Deployment and CronJob.
   Each service can select its own tag; review compatibility across services
   before merging. The image controller never changes running pods directly,
   and the other demos' images are not managed by this lesson.

Wait for resources to be created before checking their Ready conditions:

```bash
for name in inspector-api notes-api worker ui-gateway; do
  kubectl wait --for=create imagepolicy/"$name" -n image-demo-config --timeout=600s
  kubectl wait --for=condition=Ready imagerepository/"$name" -n image-demo-config --timeout=300s
  kubectl wait --for=condition=Ready imagepolicy/"$name" -n image-demo-config --timeout=300s
done
kubectl wait --for=create imageupdateautomation/kubeplay -n image-demo-config --timeout=600s
kubectl wait --for=condition=Ready gitrepository/image-demo-writer -n image-demo-config --timeout=300s
kubectl wait --for=condition=Ready imageupdateautomation/kubeplay -n image-demo-config --timeout=300s
kubectl get imagepolicies -n image-demo-config
kubectl describe imageupdateautomation kubeplay -n image-demo-config
```

Confirm `status.lastPushCommit` is populated and inspect the commit on your bot
branch. Ready alone can also mean "no changes needed." For a fork on GitHub, open
a PR yourself, replacing the repository, base and head if overridden:

```bash
gh pr create --repo YOUR-ACCOUNT/Code-Snippets --base main \
  --head feature/flux-image-updates --title "Update KubePlay images" \
  --body "Image updates proposed by Flux; review the selected versions before merging."
```

After reviewing and merging, wait for the image in Kubernetes to match the Git
commit. The source and Kustomization each poll every minute:

```bash
kubectl get deployments -n flux-image-demo \
  -o 'custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image'
for name in inspector-api notes-api worker ui-gateway; do
  kubectl rollout status deployment/"$name" -n flux-image-demo --timeout=300s
done
kubectl port-forward -n flux-image-demo service/ui-gateway 9899:80
```

Open <http://localhost:9899>. A rollout status before the new Git revision is
reconciled can report success for the old image; check the image value first.
To repeat the lesson, widen the policy to another minor range and publish that
change on the reconciled branch. Resetting only the Deployment in Kubernetes
will be corrected by GitOps and does not demonstrate a new image commit. Redis
uses a persistent 1Gi volume; application demo credentials are not production
secrets. Do not store real data in this lesson.

#### Troubleshooting And Removing Only This Lesson

- Missing image CRDs or controller Deployments: check the managed extension
  provisioning status and its two image-controller settings.
- Writer GitRepository or automation not Ready: use `kubectl describe` above,
  check the Secret's namespace/name, token expiry and repository Contents write
  permission. Do not print the Secret data.
- No selected image: inspect ImageRepository events for registry/network failures
  and ImagePolicy conditions for a range with no matching tags.
- No rollout after a successful push: confirm the proposal was merged into
  `git_branch`, and inspect `image-demo-config-images` and the Azure configuration.

To stop proposing updates, set `spec.suspend: true` in
[imageupdateautomation.yaml](gitops/image-automation/imageupdateautomation.yaml)
and publish the change to the reconciled branch. Do not rely on a temporary
kubectl patch: GitOps can restore it.

To remove the lesson while keeping both existing lessons, explicitly apply:

```bash
export ARM_SUBSCRIPTION_ID="$(az account show --query id --output tsv)"
terraform -chdir=terraform plan -var='enabled_demos=["kustomize","helm"]'
terraform -chdir=terraform apply -var='enabled_demos=["kustomize","helm"]'
```

Adjust the retained list to your actual lessons. Pruning removes the sample and
its Git-owned automation resources; the optional image controllers are disabled.
Removing the application namespace also removes its Redis PVC. Confirm the
backing PV/disk is deleted according to its reclaim policy; retained storage
can otherwise continue to incur charges. The Helm lesson's separate Redis volume
is unaffected.
The operator-created Secret and configuration namespace may remain, so after
removal confirm no other resources use them, delete the write Secret, and revoke
the GitHub token. Delete the bot branch if no longer needed. For full teardown,
use [cleanup.sh](cleanup.sh); it destroys all lessons and the shared cluster.

### Deploy A Helm Chart From Another Repository

The [gitops/helm](gitops/helm) directory deploys the KubePlay chart from
[kasunsjc/k8s-demo-sample-app](https://github.com/kasunsjc/k8s-demo-sample-app)
(`deploy/helm/kubeplay`). The managed extension already includes `source-controller`
and `helm-controller`. Enable its separate Azure Flux configuration with:

```bash
bash deploy.sh --demo helm
```

The default Helm path is `./AKS-Flux-Extension/gitops/helm`; override
`gitops_helm_path` in your ignored variables file only for a different repository layout.

Both configurations refer to the same configured Git repository and branch, but
appear as separate rows in the Azure portal's **GitOps** configuration list:

| Azure Flux configuration | Flux Kustomization | Application | Delivery |
| --- | --- | --- | --- |
| `cluster-config` | `cluster-config-apps` in `cluster-config` | Podinfo in `flux-demo` | Plain Kustomize resources at `gitops_path` |
| `helm-demo-config` | `helm-demo-config-helm` in `helm-demo-config` | KubePlay in `kubeplay-helm` | GitRepository and HelmRelease at `gitops_helm_path` |

Neither configuration depends on the other, so a failed Helm release does not block
Podinfo reconciliation or make `cluster-config` non-compliant.
`cluster-config` is the Azure Flux configuration and source namespace, not an application.
Use `--demo kustomize` on a fresh setup to deploy only the basic Kustomize sample,
or `--demo helm` for Helm only.

The Helm path contains these Flux resources:

1. A `GitRepository` (`helm-demo-chart`) clones the chart repository.
2. A `HelmRelease` (`helm-demo-kubeplay`) builds the chart from the Git path and
   installs the `helm-demo-kubeplay` release into the `kubeplay-helm` namespace,
   with values set inline in
   [helmrelease.yaml](gitops/helm/helmrelease.yaml).

The release explicitly uses the `helm-demo-deployer` service account defined in
[rbac.yaml](gitops/helm/prerequisites/rbac.yaml). Its Role and RoleBinding allow Helm to manage
release Secrets and the chart's resource types only within `kubeplay-helm`, without
cluster-wide permissions. The managed extension otherwise defaults to a
`flux-applier` service account in the HelmRelease's namespace; the account created
for `helm-demo-config` does not grant access to an account in `kubeplay-helm`.
Keep the Role's resource list in sync when adding new resource types to the chart.

> **Why are a service account and RBAC needed here?**
> In this managed-extension setup, the Helm controller is configured with
> `--default-service-account=flux-applier`. It impersonates a service account in
> the HelmRelease's namespace instead of using its own controller permissions.
> Service accounts with the same name in different namespaces are different
> identities: permissions for `helm-demo-config/flux-applier` do not authorize
> `kubeplay-helm/flux-applier`.
>
> This demo explicitly selects `helm-demo-deployer` with
> `spec.serviceAccountName`. The ServiceAccount supplies the identity, the Role
> grants namespace-scoped permissions, and the RoleBinding connects them.
> Helm needs access to Secrets to store release history, plus permission to
> manage the chart's resources. Without these permissions, installation can
> fail with `secrets is forbidden` before any application pods are created.
>
> With a typical OSS Flux installation, the Helm controller's own service
> account already has broad permissions, so separate per-release RBAC may not
> be necessary. OSS Flux also supports restricted service-account impersonation.
> This distinction is about controller configuration, not the chart source:
> switching from `GitRepository` to `HelmRepository` does not remove the need
> for deployment permissions. The [prerequisites](gitops/helm/prerequisites)
> are included automatically; no manual RBAC command is needed for this demo.

All demo-owned Flux identities use the `helm-demo` prefix. The configuration
namespace (`helm-demo-config`) and application namespace (`kubeplay-helm`) isolate this
demo from future Blob, OCI, or other Flux demonstrations on the same cluster.
Chart-internal names such as `redis` and `ui-gateway` remain unchanged inside the
application namespace to preserve service discovery. The managed `flux-system`
controllers and AKS infrastructure are shared, not owned by this individual demo.

The chart's images are pulled from Docker Hub (`kasunsjc/kubeplay-<service>:0.1.2`), so no
container registry needs to be attached to the cluster. `helmrelease.yaml` overrides each
service's `image` value to match those repository names. Ingress is disabled because the
app routing add-on is not enabled.

```bash
kubectl get gitrepositories,helmreleases -n kubeplay-helm
kubectl get gitrepositories,kustomizations -n helm-demo-config
kubectl wait --for=condition=Ready helmrelease/helm-demo-kubeplay -n kubeplay-helm --timeout=600s
kubectl port-forward -n kubeplay-helm service/ui-gateway 8080:80
```

Check the service name and port with `kubectl get svc -n kubeplay-helm`. To demonstrate
GitOps for Helm, change a value such as `ui.title` or `inspector.replicas` in
`helmrelease.yaml`, publish it, and watch the release upgrade. Chart changes pushed to
the chart repository are picked up too (`reconcileStrategy: Revision`).

Helm drift detection is enabled: Flux checks the installed resources against the
stored Helm release manifest and corrects manual changes. For example, scale the
`inspector-api` Deployment to one replica and watch Flux restore the declared count:

```bash
kubectl scale deployment/inspector-api -n kubeplay-helm --replicas=1
kubectl get deployment inspector-api -n kubeplay-helm --watch
```

The chart's inspector HPA is disabled in this demo so it does not conflict with
drift correction of the replica count.

This example uses a Helm chart stored in Git, not a published `HelmRepository`.
Flux fetches the Git source, packages the chart as a `HelmChart`, and the Helm
controller installs it through the `HelmRelease`. Docker Hub stores the application
images; it is not the chart source.

When migrating an existing combined setup, temporarily disable garbage collection
on the old Kustomization in Terraform and apply that change first. Enable the
separate Helm configuration and wait for it to become Ready. Then remove the Helm
path from the old configuration (or `helm` from its root Kustomize resources) and
wait for reconciliation before restoring garbage collection on any retained
Kustomization. Disabling pruning during the handoff is important: overlapping
reconciliations can reclaim ownership and otherwise uninstall the Helm release.

## 2. Configure And Deploy

Run from the repository root:

```bash
cd AKS-Flux-Extension
az login
az account set --subscription "<your-subscription-name>"
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

The deployment and cleanup scripts use the active Azure CLI subscription for
Terraform automatically. Select the intended subscription with `az account set`
before running them.

Edit the ignored `terraform/terraform.tfvars`:

```hcl
git_repository_url = "https://github.com/YOUR-ACCOUNT/YOUR-APP-REPO.git"
git_branch         = "main"
gitops_path        = "./apps"
```

Use a distinct `project` or `environment` if the default resource names already
exist. Set `kubernetes_version` only if you need a particular supported version;
otherwise AKS selects its regional default.

```bash
bash deploy.sh --demo kustomize
kubectl config current-context
```

### Choose The Demo

```bash
bash deploy.sh --demo setup             # Shared AKS cluster and Flux extension only
bash deploy.sh --demo kustomize         # Shared infrastructure + basic Git/Kustomize demo
bash deploy.sh --demo helm              # Shared infrastructure + Helm chart-in-Git demo
bash deploy.sh --demo image-automation  # Shared infrastructure + image update proposals
bash deploy.sh --demo all               # Shared infrastructure + all three demos
```

No argument defaults to `kustomize`, preserving the first article's command.
You can start directly with Helm; you do not need to deploy Kustomize first.
All modes reuse the same Terraform state and shared infrastructure.
`setup` does not require a Git URL when no demo exists.

Selections are **additive**: the script reads existing Flux configuration resources
from Terraform state and keeps those demos enabled. Running Helm after Kustomize
retains both; adding image automation retains them too. Running `setup` later
does not remove any enabled lesson. State-read errors stop
deployment rather than treating an unreadable state as an empty one.
Only selected or already-deployed demos are provisioned; setting a GitOps path
alone does not enable a demo.

Additional Terraform apply options can follow the selection, for example
`bash deploy.sh --demo helm -parallelism=2`. The script supplies `enabled_demos`
itself, so do not pass it as an override. For direct Terraform commands, always
specify the complete desired `enabled_demos` list: Terraform's default is only
Kustomize and does not implement the script's additive behavior.
Existing `cluster-config` state is automatically moved to its new indexed address
without recreating the Azure configuration.

The script registers required resource providers, validates local files, and runs
`terraform apply` with automatic plan approval; it does not pause to display the
plan for approval. Review your variables before running it. It then merges AKS
credentials into `~/.kube/config` (or the first file in an existing `KUBECONFIG`
setting), selects the AKS context, and displays Flux source and reconciliation
status. It does **not** validate remote application manifests or wait for a
particular Deployment. It does not apply application manifests directly: only Flux
deploys the workload.

The selected context persists after the script exits; no manual export is needed.
Existing contexts are retained. If you previously exported the demo-local
`KUBECONFIG`, run `unset KUBECONFIG` before deployment to use `~/.kube/config`.
Use the same `KUBECONFIG` setting for deployment and cleanup.

Defaults create `rg-flux-demo`, `aks-flux-demo`, and `rg-flux-demo-nodes`.
Provisioning typically takes several minutes. Initial reconciliation can take
longer than its normal 60-second interval. A successful Terraform apply alone
does not prove that Git reconciliation succeeded.

## 3. Inspect The Extension And Configuration

Install the Azure CLI inspection extensions if they are not already installed:

```bash
az extension add --name k8s-extension --upgrade
az extension add --name k8s-configuration --upgrade

RESOURCE_GROUP="$(terraform -chdir=terraform output -raw resource_group_name)"
CLUSTER_NAME="$(terraform -chdir=terraform output -raw cluster_name)"

az k8s-extension show --resource-group "$RESOURCE_GROUP" \
  --cluster-name "$CLUSTER_NAME" --cluster-type managedClusters --name flux

az k8s-configuration flux show --resource-group "$RESOURCE_GROUP" \
  --cluster-name "$CLUSTER_NAME" --cluster-type managedClusters --name cluster-config

kubectl get pods -n flux-system
kubectl get gitrepositories.source.toolkit.fluxcd.io -n cluster-config
kubectl get kustomizations.kustomize.toolkit.fluxcd.io -n cluster-config
```

These commands inspect the Kustomize demo. For Helm-only deployments, use
`--name helm-demo-config` and `-n helm-demo-config` instead of `cluster-config`.
For `--demo setup`, only the shared controllers in `flux-system` are installed.

Expect the extension provisioning state to be `Succeeded`, the configuration to
become `Compliant`, and the GitRepository and `apps` Flux Kustomization to report
`READY=True`. Azure-generated object names may include the configuration-name
prefix. Verify your own application separately:

```bash
APP_NAMESPACE="<your-app-namespace>"
APP_DEPLOYMENT="<your-deployment-name>"
kubectl get deployment,pods,service -n "$APP_NAMESPACE"
kubectl rollout status deployment/"$APP_DEPLOYMENT" -n "$APP_NAMESPACE" --timeout=300s
```

In the Azure portal, open the AKS resource and select **GitOps**, then
**cluster-config**, to inspect configuration objects and their compliance state.

## 4. Demonstrate A Git-Driven Change

In your external application repository, change a Deployment's replica count or
image tag. Commit and push those changes to the **same repository and branch**
configured in Terraform, using your normal
feature-branch and PR workflow. When tracking `main`, merge the PR before expecting
a change in AKS.

```bash
kubectl get deployment "$APP_DEPLOYMENT" -n "$APP_NAMESPACE" --watch
```

Within a few reconciliation intervals, the Deployment reflects the Git change.
Inspect Kustomization status to associate
the applied revision with your Git commit. No second Terraform apply is needed
for workload-only changes.

## 5. Demonstrate Drift Correction

Once the committed replica count has reconciled, introduce a manual change:
use a replica count different from Git, and choose a Deployment not managed by
an HPA or another scaling controller.

```bash
kubectl scale deployment/"$APP_DEPLOYMENT" -n "$APP_NAMESPACE" --replicas=1
kubectl get deployment "$APP_DEPLOYMENT" -n "$APP_NAMESPACE" --watch
```

Flux restores the replica count declared in Git, normally within a few intervals.
For a persistent change, edit Git rather than using `kubectl scale`.
To roll back, revert the workload change in Git and publish the revert through
the same branch/PR workflow; Flux reconciles the reverted state.

The `apps` Kustomization enables pruning (`garbage_collection_enabled = true`).
Resources previously managed by it are deleted when removed from the source.
Use disposable resources for pruning experiments: removing a Namespace can delete
**all its contents**. If migrating an already-deployed version of this demo, review
the Terraform plan: removing the former `infra` Kustomization or changing the source
path can prune the old sample resources, including its namespace.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Source is not ready | Public repo URL, published branch, and Git connectivity. |
| Path not found | `gitops_path` is relative to the repository root, not your local working directory. |
| Namespace or prerequisite missing | Include it in the external configuration or provision it before reconciliation. |
| Pods are Pending | Node capacity, VM quota and scheduling events. |
| ImagePullBackOff | Application image registry connectivity, tag and pull credentials. |
| Azure shows Non-compliant initially | Allow reconciliation time, then inspect source and Kustomization errors. |
| Script completes but app is missing | Inspect Flux conditions; Terraform provisioning does not guarantee successful workload reconciliation. |

```bash
kubectl describe gitrepositories.source.toolkit.fluxcd.io -n cluster-config
kubectl describe kustomizations.kustomize.toolkit.fluxcd.io -n cluster-config
kubectl logs -n flux-system deployment/source-controller --tail=100
kubectl logs -n flux-system deployment/kustomize-controller --tail=100
kubectl get events -n "$APP_NAMESPACE" --sort-by=.lastTimestamp
```

Do not install a second self-managed Flux instance over the extension. Private
Git repositories require additional authentication configuration and are outside
this credential-free demo. Do not put tokens in URLs, manifests, or committed tfvars.

## Cleanup And Cost

AKS worker VMs, disks, and networking incur charges even though the control plane
uses the Free tier. Delete the demo when finished:

```bash
bash cleanup.sh
```

Type `destroy` to confirm cleanup. Terraform's destroy plan is then approved
automatically, without a separate plan review prompt. Terraform deletes the Flux
configuration before the extension, then the cluster and resource group. After a
successful Terraform destroy, the script removes the demo cluster's context,
cluster, and unreferenced user entries from the active kubeconfig, but retains the file
and unrelated contexts.
It verifies that both known resource groups are absent before removing local state
and the `.terraform` provider directory. If destroy fails, the kubeconfig is left
intact for investigation; if verification fails, it preserves state for retry. It
only removes entries belonging to the destroyed demo; it does not delete shared kubeconfig files.

Use the same subscription, variables and local state used for deployment. For an
interrupted initial apply, `terraform destroy` also removes resources recorded in
partial state; resource-group outputs might not yet be available for the extra
group-absence checks. Never remove state manually to work around a failed destroy.
The source repository and your ignored tfvars are retained.
Application resources such as public IPs or persistent disks may depend on your
external manifests and retention policies; check for retained resources after
cleanup. The group checks only cover the demo's two known resource groups.

## Local Validation

```bash
terraform -chdir=terraform fmt -check
terraform -chdir=terraform init -backend=false -input=false
terraform -chdir=terraform validate
shellcheck -S warning -e SC2034,SC2046,SC2207 deploy.sh cleanup.sh test-deploy.sh test-image-automation.sh
bash test-deploy.sh
bash test-image-automation.sh
# Mock-provider plan tests require Terraform >= 1.7; no Azure access is used.
terraform -chdir=terraform test
yamllint -d '{extends: relaxed, rules: {line-length: {max: 200}}}' gitops
kubectl kustomize gitops/kustomize
kubectl kustomize gitops/helm
kubectl kustomize gitops/image-automation
```

The image-automation build and its regression test fetch the pinned public
KubePlay base from GitHub. They require Git and outbound GitHub access, but do not
contact Azure or the Kubernetes API.

Validate your external application manifests in their own repository before
publishing, using its existing lint, Kustomize, or Helm checks.

## References

- [Microsoft Learn: GitOps with Flux v2](https://learn.microsoft.com/azure/azure-arc/kubernetes/tutorial-use-gitops-flux2)
- [Flux configuration parameters](https://learn.microsoft.com/azure/azure-arc/kubernetes/gitops-flux2-parameters)
- [AKS cluster extensions](https://learn.microsoft.com/azure/aks/cluster-extensions)
- [Terraform Flux configuration](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/kubernetes_flux_configuration)
- [Terraform cluster extension](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/kubernetes_cluster_extension)
- [Podinfo](https://github.com/stefanprodan/podinfo)
- [KubePlay demo application](https://github.com/kasunsjc/k8s-demo-sample-app)
