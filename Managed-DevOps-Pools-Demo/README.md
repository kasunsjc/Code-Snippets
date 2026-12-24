# Managed DevOps Pools build agents

Provision a Managed DevOps Pool and run a sample Azure Pipelines build on it.

## Architecture

```mermaid
flowchart LR
    User["Deployer - az login identity"]

    subgraph Azure["Azure subscription"]
        subgraph RG["Dedicated resource group"]
            DevCenter["Dev center"]
            DCProject["Dev center project"]
            Pool["Managed DevOps Pool - Ubuntu 24.04 Gen 2 NVMe on D2ds_v6, stateless, autoscale 0-3 + automatic standby"]
        end
        Agents["Microsoft-managed agent VMs"]
    end

    subgraph ADO["Azure DevOps organization"]
        subgraph Project["Azure DevOps project"]
            AgentPool["Agent pool - same name as the pool"]
            Repo["Test repository - azure-pipelines.yml"]
            Pipeline["Test pipeline"]
        end
    end

    User -->|"deploy.sh / Terraform"| RG
    User -->|"run-pipeline.sh - REST API"| Repo
    Repo --> Pipeline
    DevCenter --> DCProject --> Pool
    Pool -->|"Registers using the deployer's identity"| AgentPool
    Pipeline -->|"pool.name"| AgentPool
    AgentPool -->|"Job queued"| Pool
    Pool -->|"Provisions on demand"| Agents
    Agents -->|"Runs job and reports results"| Pipeline
```

Terraform creates the Azure resources. When the pool is created, Managed DevOps Pools uses the deployer's identity to create a matching agent pool in the configured Azure DevOps project. Queued jobs start agent VMs in Microsoft-managed infrastructure. The VMs are not created in your resource group.

## Authentication

This demo uses **your signed-in Azure CLI identity** (`az login`) for both Azure and Azure DevOps. You don't need a personal access token (PAT), service connection, managed identity, or `az devops login`. `deploy.sh` and `cleanup.sh` use the active `az account` subscription, and Terraform authenticates with that same session.

Managed DevOps Pools uses this identity to create the agent pool in Azure DevOps, so **the same user must have access to both Azure and the Azure DevOps organization**:

- **Azure:** permission to create the demo resources in the subscription. See [Prerequisites](#prerequisites).
- **Azure DevOps:** membership in the organization and target project, plus **Creator** or **Administrator** permission for agent pools in that project. Check these at `https://dev.azure.com/<org>/_settings/users` and in Project settings → Agent pools → Security.

If the deployment succeeds but the pool doesn't appear in Azure DevOps, the identity usually lacks project membership or agent pool permissions.

## What this creates

Terraform creates a **new dedicated resource group**, dev center, dev center project, and Managed DevOps Pool. The pool is made available to one existing Azure DevOps project. It runs Linux VMs with Microsoft's prebuilt Azure Pipelines Ubuntu 24.04 Gen 2 NVMe image (`ubuntu-24.04-g2-nvme`), so no custom image or provisioning script is needed. The image tracks the latest version; software can change over time.

The default `Standard_D2ds_v6` is a small general-purpose VM (2 vCPU, 8 GB) from the Ddsv6 family. v6 sizes support only NVMe disks, so they need the `-nvme` image; set `image_name = "ubuntu-24.04-g2"` if you choose a SCSI size such as `Standard_D2ads_v5`. Three agents need 6 vCPUs of **Managed DevOps Pools** quota for that family. This is separate from the Compute quota on the subscription's Usage + quotas page, and new subscriptions often start at 0 or 5 vCPUs per family. Choose a [supported region and VM size](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/regions) with available quota; `eastus` is only an example. Agents are **stateless** (discarded after each job); stateful agents can reuse caches but retain state between jobs.

**Autoscaling:** the pool scales from zero up to `maximum_agents` (default 3, which needs 6 vCPUs of quota with the default VM size) as jobs are queued, and jobs beyond that limit wait. It also uses [automatic standby agents](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/configure-scaling): Azure learns from the pool's job history and keeps agents warm ahead of expected demand, so jobs skip the 5–10 minute provisioning wait. The image `buffer` setting is `*` because it only splits standby agents between images (percentages must total 100); it does not set how many standby agents run. `prediction_preference` trades cost for speed, from `MostCostEffective` (fewest idle agents) through `Balanced` (the default) to `BestPerformance`. Predictions need some job history, so a new pool behaves like on-demand scaling at first. Standby agents are billed while idle. Actual concurrency is also limited by your Azure DevOps self-hosted parallel jobs and Managed DevOps Pools vCPU quota.

## Prerequisites

- An Azure subscription and Azure DevOps Services organization connected to the same Microsoft Entra tenant as the deployer, plus an existing project and repository. Terraform creates a new, dedicated resource group: destroying the demo deletes **everything** in it. Do not import or reuse a shared resource group.
- Azure CLI, Terraform >= 1.7, and access to download the AzureRM and AzAPI providers. Sign in interactively as the Azure DevOps member who creates the pool. This demo uses the Azure CLI session, not a PAT or service connection.
- Azure **Contributor** at a scope that permits creating the resource group, dev center, project, and pool. The pool alone can be managed with the narrower **DevOps Infrastructure Contributor** role; subscription-level provider registration also requires `*/register/action`. Ask an administrator to register providers if needed. See [permissions and prerequisites](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/prerequisites).
- The deployer must be an organization member, a member of the target project, and have **Administrator** or **Creator** project-level agent pool permissions. For subsequent pool updates, the deployer also needs **Administrator** on the organization-level agent pool. Pool administrators must authorize the sample pipeline to use it.
- Sign in and select the subscription. `deploy.sh` registers `Microsoft.DevOpsInfrastructure`, `Microsoft.DevCenter`, and `Microsoft.Compute` and waits for registration to finish, so your account needs `*/register/action` (included in Contributor and Owner). Otherwise, ask an administrator to register them first.

  ```bash
  az login
  az account set --subscription "<subscription-id-or-name>"
  az account show --output table
  ```

- In Azure portal **Quotas**, select **Managed DevOps Pools**, the region, and the chosen VM family. Ensure sufficient regional quota for the VM's vCPUs × maximum agents; this is separate from ordinary Compute quota. Request an increase if necessary. Check SKU availability in the chosen region.
- An available Azure DevOps **self-hosted parallel job** in Organization settings → Pipelines → Parallel jobs. This organization-wide limit is shared with other self-hosted pipelines and is separate from maximum agents. See [pricing and parallel jobs](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/pricing).

## Deploy

From the repository root, enter the demo directory and copy the [example variables file](./terraform/terraform.tfvars.example) to the ignored `terraform/terraform.tfvars`. Set your Azure DevOps organization and project. Terraform appends a random 5-character suffix to the resource group, dev center, and pool names, so each deploy after cleanup gets new names; `deploy.sh` prints the final pool name. Project names can contain spaces. Keep the same file and state for cleanup.

```bash
cd Managed-DevOps-Pools-Demo
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
# Edit terraform/terraform.tfvars before continuing.
./deploy.sh
```

The script uses the active Azure CLI subscription, initializes Terraform, and prints the pool name after applying. Review the plan before approving it: confirm it targets the intended subscription and creates a new, dedicated resource group. AzureRM manages the resource group, dev center, and project. AzAPI manages the pool with the `2024-10-19` API to preserve the explicit `CreatorOnly` pool permissions. Terraform providers don't register resource providers themselves; `deploy.sh` registers them before running Terraform.

## Run and verify

After Terraform finishes, `deploy.sh` runs [`run-pipeline.sh`](./run-pipeline.sh), which uses the Azure DevOps REST API with your `az login` identity to:

1. Create an Azure Repos repository named after the pool in the configured project.
2. Commit [`azure-pipelines.yml`](./azure-pipelines.yml), [`load-pattern-pipeline.yml`](./load-pattern-pipeline.yml), and [`weekend-pattern-pipeline.yml`](./weekend-pattern-pipeline.yml) with `REPLACE_WITH_POOL_NAME` replaced by the pool name.
3. Create a YAML pipeline for each file (`<pool>`, `<pool>-load-pattern`, `<pool>-weekend-pattern`) and authorize only those pipelines to use the pool.
4. Queue a run of the `<pool>` test pipeline, print its URL, and wait up to 30 minutes for the result. The script fails if the run doesn't succeed.

Your identity needs permission to create repositories and pipelines in the project (project Contributors have this). Run `./run-pipeline.sh` again at any time to queue another run; it reuses the existing repository and pipelines, and adds any that are missing.

The build prints agent name, OS, and architecture, verifies that `Agent OS` is `Linux`, and publishes a `sample-build` artifact containing `hello.txt`. In Project settings → Agent pools → the pool, inspect the agent/job history while the run is active. The agent can disappear after completion because it is stateless.

### Simulated usage pattern for automatic standby

Automatic standby agents predict demand from the pool's job history. Two scheduled pipelines generate a repeatable pattern so you can watch the predictions adapt:

| Pipeline | Schedule (UTC) | Load |
|---|---|---|
| `<pool>-load-pattern` | Mon–Fri 07:00, 11:00, 15:00 | 3 parallel jobs, 5 minutes each |
| `<pool>-weekend-pattern` | Sat–Sun 09:00, 14:00 | 1 job, 5 minutes |

After several days to weeks of history, Managed DevOps Pools should start agents shortly before the weekday bursts and keep fewer agents on weekends. Compare the pool's **Agents** and **Metrics** views in the Azure portal over time. Azure DevOps cron schedules are always in UTC; edit the `cron` values to match your time zone. Each burst runs only as many jobs at once as you have self-hosted parallel jobs. Together the schedules use about one agent-hour per weekday plus the standby agents, so disable the pipelines or run `./cleanup.sh` when you're finished.

## Troubleshooting

- **`MissingSubscriptionRegistration`:** rerun `./deploy.sh`, which registers the providers and waits, or run `az provider register --namespace <namespace> --wait` for the namespace named in the error. Terraform continues from the existing state.
- **Provider registration or deployment denied:** confirm the selected subscription and provider registration states, Azure role scope, Azure DevOps organization/project membership, and project pool permissions above. Role and registration changes may take time to propagate. Review the Azure deployment error and pool provisioning state before retrying.
- **Quota or SKU unavailable:** check the Managed DevOps Pools quota for the region and VM family (not just Compute quota); request more or choose another supported region/SKU. Pool name conflicts require another pool name.
- **Pool not found or pipeline unauthorized:** confirm the YAML pool name, the configured organization and project, and project pool visibility. Permit the individual pipeline as above. Pool creator/admin permissions and pipeline use permissions are different.
- **Job stays queued:** check available self-hosted parallel jobs, maximum agents, active jobs and quota. Until automatic standby has learned the pool's usage, the first agent needs time to provision; inspect the pool's Azure provisioning status and Azure DevOps job diagnostics if it remains queued.

## Cost and security

Charges include VM compute while agents are provisioned, OS disk/storage and possible network egress, plus any paid Azure DevOps self-hosted parallel jobs. For an estimate, multiply the selected VM's regional hourly rate by expected agent hours, then add storage, egress, and extra parallel-job charges; the actual bill depends on region, SKU, usage and pricing. Use the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/) and [Managed DevOps Pools pricing](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/pricing). Standby agents add idle VM cost; `MostCostEffective` keeps that to a minimum. Set `maximum_agents` to what you can actually use. Destroy promptly.

Only the creator is configured as pool administrator and only the named project is selected. Restrict repository write access and pipeline authorization: code executed by an agent is trusted with the job's permissions. Do not put credentials in YAML, tfvars, output, or logs. Use scoped service connections and secret variables/Key Vault if a real build needs them. Terraform state can contain sensitive metadata: keep it private and out of Git; use encrypted remote state with access controls for shared use. `terraform.tfvars` is ignored, but arbitrary `.tfvars` filenames are not.

## Clean up

From the demo directory, select the same Azure CLI subscription used for deployment and keep the original variables and local state:

```bash
./cleanup.sh
```

The script asks for confirmation, runs `terraform destroy`, and verifies that the Azure resource group is gone. Deleting the Azure pool resource does **not** remove the agent pool from Azure DevOps, so the script then deletes the test pipeline and repository and the organization agent pool with the same name through the Azure DevOps REST API, using your `az login` identity (requires **Administrator** on that agent pool, which the creator has). Finally it removes local state, its backup, and `.terraform/`. It keeps `terraform.tfvars` and `.terraform.lock.hcl` for reuse. If anything in Azure DevOps can't be deleted, the script prints a warning; remove it manually (deleted repositories go to the project's repository recycle bin). Provider registrations, quota grants, and the pre-existing organization/project/repository are not Terraform resources.

Never delete state after a failed destroy. If cleanup stops because Terraform has no resource group outputs (for example after an interrupted deployment), check the state with `terraform -chdir=terraform state list` and review `terraform -chdir=terraform plan -destroy` with `ARM_SUBSCRIPTION_ID` set to the deployment subscription. If the plan still shows demo resources, run `terraform -chdir=terraform destroy` with the same subscription and variables. Check that `az group exists --name "<resource-group-name>"` returns `false` in that subscription before deleting local files manually.

## References

- [Managed DevOps Pools overview](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/)
- [Create a pool using the Azure portal](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/quickstart-azure-portal)
- [Configure images](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/configure-images) and [security](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/configure-security)
- [Pool ARM/AzAPI schema](https://learn.microsoft.com/en-us/azure/templates/microsoft.devopsinfrastructure/2024-10-19/pools)
