variable "project" {
  description = "Short project name used for naming (e.g. the node resource group)."
  type        = string
  default     = "hubble"
}

variable "environment" {
  description = "Environment name used for naming (e.g. the node resource group)."
  type        = string
  default     = "demo"
}

variable "resource_group_name" {
  description = "Name of the resource group."
  type        = string
  default     = "rg-hubble-demo"
}

variable "location" {
  description = "Azure region for all resources."
  type        = string
  default     = "northeurope"
}

variable "cluster_name" {
  description = "Name of the AKS cluster."
  type        = string
  default     = "aks-hubble-demo"
}

variable "kubernetes_version" {
  description = "Kubernetes version (1.29+ for ACNS L7 policies). Leave null for the region's default version."
  type        = string
  default     = null
}

variable "node_vm_size" {
  description = "VM size for the system node pool."
  type        = string
  default     = "Standard_D4s_v3"
}

variable "node_count" {
  description = "Initial number of nodes in the system node pool."
  type        = number
  default     = 2
}

variable "node_min_count" {
  description = "Minimum node count for the cluster autoscaler."
  type        = number
  default     = 2
}

variable "node_max_count" {
  description = "Maximum node count for the cluster autoscaler."
  type        = number
  default     = 4
}

variable "pod_cidr" {
  description = "Pod CIDR for the Azure CNI overlay network."
  type        = string
  default     = "192.168.0.0/16"
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default = {
    project     = "aks-cilium-hubble-troubleshooting"
    environment = "demo"
    managed_by  = "terraform"
  }
}
