variable "location" {
  description = "Azure region for the resource group, Fleet, and member clusters."
  type        = string
  default     = "eastus"
}

variable "kubernetes_version" {
  description = "Older Kubernetes version to deploy to all member clusters."
  type        = string
  default     = "1.34"
}

variable "target_kubernetes_version" {
  description = "Kubernetes version used by the full-upgrade command by default."
  type        = string
  default     = "1.35"
}

variable "node_vm_size" {
  description = "VM size for each member cluster's single system node."
  type        = string
  default     = "Standard_D2s_v3"
}
