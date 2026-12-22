# Copilot Instructions

## Repository Skills

This repository defines reusable Copilot skills under `.github/skills/`. Prefer
invoking the relevant skill over re-deriving these workflows from scratch:

| Skill | Use when |
|---|---|
| [`branch-pr-workflow`](./skills/branch-pr-workflow/SKILL.md) | Starting **any** task that changes files in this repo — ensures work happens on a feature branch, never on `main`. |
| [`scaffold-new-demo`](./skills/scaffold-new-demo/SKILL.md) | Adding a new demo/example/tutorial folder to the repo. |
| [`readme-sync`](./skills/readme-sync/SKILL.md) | Regenerating the root `README.md` after adding/renaming/removing a demo folder. |
| [`terraform-lifecycle`](./skills/terraform-lifecycle/SKILL.md) | Authoring, validating, or tearing down Terraform-based demos. |

## Branching Strategy

- The `main` branch is **protected** and does not accept direct pushes.
- Always create a **feature branch** before making any changes.
- Use the naming convention: `feature/<short-description>` (e.g., `feature/add-cilium-gateway-api`).
- Commit changes to the feature branch and open a **pull request** to merge into `main`.

## Coding Best Practices

- Follow existing code style and conventions in each project folder.
- Use descriptive commit messages that explain *what* changed and *why*.
- Keep changes focused — one logical change per branch/PR.
- Do not commit secrets, credentials, or sensitive values. Use environment variables or parameter files.
- Ensure shell scripts use `set -e` for strict error handling.
- Test scripts and templates locally before committing when possible.
- Use consistent indentation (spaces, not tabs) across all file types.

## Demo Scripts (`deploy.sh` / `cleanup.sh`)

Keep demo scripts short, readable, and linear, matching the existing pattern (e.g., `AKS-ACNS-Cilium-Terraform/` and `AKS-Cilium-WireGuard-Demo/`). Prefer clarity over exhaustive edge-case handling.

- Start with `#!/usr/bin/env bash` and `set -euo pipefail`, then derive `SCRIPT_DIR` and `TF_DIR`.
- Use the active Azure CLI subscription: `az account show --output none`, then `export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"`. Don't require users to export variables manually.
- Use tool defaults instead of overriding them. For example, run `az aks get-credentials --overwrite-existing` without `--file`, and don't set or unset `KUBECONFIG`.
- `deploy.sh`: check required tools, run `terraform init` and `apply`, read names via `terraform output -raw`, fetch credentials, apply manifests, and print next steps.
- `cleanup.sh`: ask for `y/N` confirmation, read outputs, run `terraform destroy`, then remove the lab's kubeconfig context, cluster, and user (`kubectl config delete-context/delete-cluster/delete-user ... || true`), and finally delete local state and `.terraform`.
- Avoid complex `jq` pipelines, Terraform state parsing, and nested helper logic unless the demo genuinely needs them. Keep each script around 40–60 lines where possible.
- Keep scripts compatible with macOS's default bash 3.2 (e.g., avoid `${var,,}` and `mapfile`).
- Run `shellcheck` on new or changed scripts.

## AKS Conventions

- Always specify a **readable, custom node resource group name** instead of relying on AKS defaults (e.g., `MC_<rg>_<cluster>_<region>`).
- Use the `nodeResourceGroup` property in Bicep or the `--node-resource-group` flag in Azure CLI.
- Follow the naming pattern: `rg-<project>-<env>-nodes` (e.g., `rg-agfc-demo-dev-nodes`).

## IaC Tools
- Use **Terraform** for infrastructure provisioning and management.
- When cleaning up, use `terraform destroy` or the provided cleanup script to avoid orphaned resources. 
- Use `terraform fmt` to format Terraform files before committing.
- Use `terraform validate` to check for syntax errors and configuration issues.
- When cleanup script is run, ensure that all resources are destroyed and no orphaned resources remain in Azure. and also remove any local state files if applicable.
- Remove any sensitive information from Terraform state files before committing to version control. Use remote state storage with proper access controls for production environments.
- Remove the Terraform provider folder when cleanup script is run to avoid any potential issues with provider versions in future deployments.