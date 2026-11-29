variable "project" {
  description = "Short project name used in Azure resource names."
  type        = string
  default     = "flux"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,19}$", var.project))
    error_message = "Use 2-20 lowercase letters, numbers or hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Environment name used in Azure resource names."
  type        = string
  default     = "demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.environment))
    error_message = "Use 2-10 lowercase letters or numbers, starting with a letter."
  }
}

variable "location" {
  description = "Azure region supporting AKS and the Flux extension."
  type        = string
  default     = "northeurope"
}

variable "kubernetes_version" {
  description = "Supported AKS version; null uses the region's default."
  type        = string
  default     = null
}

variable "node_vm_size" {
  description = "System node VM size; verify regional availability and quota."
  type        = string
  default     = "Standard_D2s_v6"
}

variable "node_count" {
  description = "Number of nodes for this non-production demo."
  type        = number
  default     = 2

  validation {
    condition     = var.node_count >= 1 && floor(var.node_count) == var.node_count
    error_message = "node_count must be a positive integer."
  }
}

variable "enabled_demos" {
  description = "Demos to manage: kustomize, helm, and/or image-automation. An empty set provisions only the shared cluster and extension."
  type        = set(string)
  default     = ["kustomize"]

  validation {
    condition     = alltrue([for demo in var.enabled_demos : contains(["kustomize", "helm", "image-automation"], demo)])
    error_message = "enabled_demos may contain only kustomize, helm, and image-automation."
  }

}

variable "gitops_image_path" {
  description = "Repository-relative image automation lesson directory, also limiting where the bot updates manifests."
  type        = string
  default     = "./AKS-Flux-Extension/gitops/image-automation"

  validation {
    condition     = can(regex("^(\\./)?[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*$", var.gitops_image_path))
    error_message = "Use a non-root repository-relative directory without traversal or trailing slashes."
  }
}

variable "image_push_branch" {
  description = "Dedicated bot-owned branch for image update commits; review and merge into git_branch."
  type        = string
  default     = "feature/flux-image-updates"

  validation {
    condition     = can(regex("^feature/[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*$", var.image_push_branch))
    error_message = "Use a dedicated feature/<name> branch with letters, numbers, underscores or hyphens."
  }
}

variable "image_git_secret_name" {
  description = "Existing Kubernetes HTTPS Git write Secret in image-demo-config; never provide its credentials to Terraform."
  type        = string
  default     = "image-demo-git-auth"

  validation {
    condition     = length(var.image_git_secret_name) <= 63 && can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.image_git_secret_name))
    error_message = "Use a Kubernetes Secret name of 1-63 lowercase letters, digits or hyphens."
  }
}

variable "git_repository_url" {
  description = "Public HTTPS Git repository containing the published demo manifests."
  type        = string
  default     = ""

  validation {
    condition     = var.git_repository_url == "" || can(regex("^https://[^/@]+/[^@]+$", var.git_repository_url))
    error_message = "Provide an HTTPS repository URL without embedded credentials."
  }
}

variable "git_branch" {
  description = "Published branch containing the GitOps paths."
  type        = string
  default     = "main"
}

variable "gitops_path" {
  description = "Repository-relative directory containing the external application's Kubernetes manifests or Kustomize configuration."
  type        = string
  default     = "./AKS-Flux-Extension/gitops/kustomize"
}

variable "gitops_helm_path" {
  description = "Optional repository-relative Helm manifests path; creates the isolated helm-demo-config Azure Flux configuration."
  type        = string
  default     = "./AKS-Flux-Extension/gitops/helm"

  validation {
    condition     = var.gitops_helm_path == null ? true : length(trimspace(var.gitops_helm_path)) > 0
    error_message = "gitops_helm_path must be null or a non-empty repository-relative path."
  }
}